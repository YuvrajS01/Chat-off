package main

import (
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"time"

	_ "modernc.org/sqlite"
)

// Store holds everything the relay knows: public keys, push endpoints, and
// ciphertext in transit.
type Store struct{ db *sql.DB }

const schema = `
CREATE TABLE IF NOT EXISTS users(uid TEXT PRIMARY KEY, list TEXT NOT NULL, sig TEXT NOT NULL, ver INTEGER NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS devices(device TEXT PRIMARY KEY, uid TEXT NOT NULL, push TEXT NOT NULL DEFAULT '') WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS devices_uid ON devices(uid);
CREATE TABLE IF NOT EXISTS otks(device TEXT NOT NULL, key TEXT NOT NULL, sig TEXT NOT NULL, PRIMARY KEY(device,key)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS fallback(device TEXT PRIMARY KEY, key TEXT NOT NULL, sig TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS queue(seq INTEGER PRIMARY KEY AUTOINCREMENT, device TEXT NOT NULL, body TEXT NOT NULL, created INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS queue_device ON queue(device, seq);
CREATE INDEX IF NOT EXISTS queue_created ON queue(created);
CREATE TABLE IF NOT EXISTS pending(device TEXT PRIMARY KEY, created INTEGER NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS blobs(id TEXT PRIMARY KEY, size INTEGER NOT NULL, expires INTEGER NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID;
`

func OpenStore(dir string) (*Store, error) {
	if err := os.MkdirAll(filepath.Join(dir, "blobs"), 0o700); err != nil {
		return nil, err
	}
	dsn := "file:" + filepath.Join(dir, "tacitly.db") +
		"?_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_pragma=busy_timeout(5000)&_pragma=secure_delete(ON)&_txlock=immediate"
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	// One connection: SQLite has a single writer anyway and this avoids lock churn.
	db.SetMaxOpenConns(1)
	if _, err := db.Exec(schema); err != nil {
		db.Close()
		return nil, err
	}
	return &Store{db}, nil
}

func (s *Store) tx(f func(*sql.Tx) error) error {
	t, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer t.Rollback()
	if err := f(t); err != nil {
		return err
	}
	return t.Commit()
}

var errStale = errors.New("stale device list")

// PutList replaces a user's signed device list and forgets devices it drops.
// It returns the removed device ids.
func (s *Store) PutList(uid, list, sig string, ver int64, devices []string) (removed []string, err error) {
	err = s.tx(func(t *sql.Tx) error {
		var cur int64
		var curList string
		switch err := t.QueryRow(`SELECT ver,list FROM users WHERE uid=?`, uid).Scan(&cur, &curList); {
		case errors.Is(err, sql.ErrNoRows):
		case err != nil:
			return err
		case ver == cur && list == curList:
			return nil
		case ver <= cur:
			return errStale
		}
		if _, err := t.Exec(`INSERT INTO users VALUES(?,?,?,?) ON CONFLICT(uid) DO UPDATE SET list=excluded.list,sig=excluded.sig,ver=excluded.ver`, uid, list, sig, ver); err != nil {
			return err
		}
		keep := map[string]bool{}
		for _, d := range devices {
			keep[d] = true
			var owner string
			err := t.QueryRow(`SELECT uid FROM devices WHERE device=?`, d).Scan(&owner)
			if err == nil && owner != uid {
				return errors.New("device belongs to another account")
			}
			if err != nil && !errors.Is(err, sql.ErrNoRows) {
				return err
			}
			if _, err := t.Exec(`DELETE FROM pending WHERE device=?`, d); err != nil {
				return err
			}
			if _, err := t.Exec(`INSERT OR IGNORE INTO devices(device,uid) VALUES(?,?)`, d, uid); err != nil {
				return err
			}
		}
		rows, err := t.Query(`SELECT device FROM devices WHERE uid=?`, uid)
		if err != nil {
			return err
		}
		for rows.Next() {
			var d string
			if err := rows.Scan(&d); err != nil {
				rows.Close()
				return err
			}
			if !keep[d] {
				removed = append(removed, d)
			}
		}
		rows.Close()
		for _, d := range removed {
			if err := dropDevice(t, d); err != nil {
				return err
			}
		}
		return nil
	})
	return
}

func dropDevice(t *sql.Tx, d string) error {
	for _, q := range []string{`DELETE FROM devices WHERE device=?`, `DELETE FROM otks WHERE device=?`, `DELETE FROM fallback WHERE device=?`, `DELETE FROM queue WHERE device=?`} {
		if _, err := t.Exec(q, d); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) DeleteUser(uid string) (devices []string, err error) {
	err = s.tx(func(t *sql.Tx) error {
		rows, err := t.Query(`SELECT device FROM devices WHERE uid=?`, uid)
		if err != nil {
			return err
		}
		for rows.Next() {
			var d string
			if err := rows.Scan(&d); err != nil {
				rows.Close()
				return err
			}
			devices = append(devices, d)
		}
		rows.Close()
		for _, d := range devices {
			if err := dropDevice(t, d); err != nil {
				return err
			}
		}
		_, err = t.Exec(`DELETE FROM users WHERE uid=?`, uid)
		return err
	})
	return
}

func (s *Store) User(uid string) (list, sig string, err error) {
	err = s.db.QueryRow(`SELECT list,sig FROM users WHERE uid=?`, uid).Scan(&list, &sig)
	return
}

// DeviceOwner returns "" for a device that is not on any list yet.
func (s *Store) DeviceOwner(device string) (string, error) {
	var uid string
	err := s.db.QueryRow(`SELECT uid FROM devices WHERE device=?`, device).Scan(&uid)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return uid, err
}

type SignedKey struct {
	Key string `json:"k"`
	Sig string `json:"s"`
}

const maxOTKs = 100

func (s *Store) PutKeys(device string, otks []SignedKey, fb *SignedKey) (int, error) {
	n := 0
	err := s.tx(func(t *sql.Tx) error {
		if err := t.QueryRow(`SELECT count(*) FROM otks WHERE device=?`, device).Scan(&n); err != nil {
			return err
		}
		for _, k := range otks {
			if n >= maxOTKs {
				break
			}
			r, err := t.Exec(`INSERT OR IGNORE INTO otks VALUES(?,?,?)`, device, k.Key, k.Sig)
			if err != nil {
				return err
			}
			c, _ := r.RowsAffected()
			n += int(c)
		}
		if fb != nil {
			_, err := t.Exec(`INSERT INTO fallback VALUES(?,?,?) ON CONFLICT(device) DO UPDATE SET key=excluded.key,sig=excluded.sig`, device, fb.Key, fb.Sig)
			return err
		}
		return nil
	})
	return n, err
}

// Claim hands out a one-time key, or the reusable fallback when none are left.
func (s *Store) Claim(device string) (k SignedKey, left int, err error) {
	err = s.tx(func(t *sql.Tx) error {
		err := t.QueryRow(`SELECT key,sig FROM otks WHERE device=? LIMIT 1`, device).Scan(&k.Key, &k.Sig)
		if errors.Is(err, sql.ErrNoRows) {
			return t.QueryRow(`SELECT key,sig FROM fallback WHERE device=?`, device).Scan(&k.Key, &k.Sig)
		}
		if err != nil {
			return err
		}
		if _, err := t.Exec(`DELETE FROM otks WHERE device=? AND key=?`, device, k.Key); err != nil {
			return err
		}
		return t.QueryRow(`SELECT count(*) FROM otks WHERE device=?`, device).Scan(&left)
	})
	return
}

type Queued struct {
	Seq  int64  `json:"seq"`
	Body string `json:"b"`
}

var errFull = errors.New("queue full")

const maxQueued = 20000

func (s *Store) Enqueue(items map[string][]string, now time.Time) (stored map[string][]Queued, unknown []string, err error) {
	stored = map[string][]Queued{}
	err = s.tx(func(t *sql.Tx) error {
		for dev, bodies := range items {
			var known, n int
			if err := t.QueryRow(`SELECT (SELECT count(*) FROM devices WHERE device=?1)+(SELECT count(*) FROM pending WHERE device=?1), (SELECT count(*) FROM queue WHERE device=?1)`, dev).Scan(&known, &n); err != nil {
				return err
			}
			if known == 0 {
				unknown = append(unknown, dev)
				continue
			}
			if n+len(bodies) > maxQueued {
				return errFull
			}
			for _, b := range bodies {
				r, err := t.Exec(`INSERT INTO queue(device,body,created) VALUES(?,?,?)`, dev, b, now.Unix())
				if err != nil {
					return err
				}
				id, err := r.LastInsertId()
				if err != nil {
					return err
				}
				stored[dev] = append(stored[dev], Queued{id, b})
			}
		}
		return nil
	})
	return
}

func (s *Store) Pending(device string, after int64, limit int) ([]Queued, error) {
	rows, err := s.db.Query(`SELECT seq,body FROM queue WHERE device=? AND seq>? ORDER BY seq LIMIT ?`, device, after, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Queued
	for rows.Next() {
		var q Queued
		if err := rows.Scan(&q.Seq, &q.Body); err != nil {
			return nil, err
		}
		out = append(out, q)
	}
	return out, rows.Err()
}

func (s *Store) Ack(device string, seqs []int64) error {
	return s.tx(func(t *sql.Tx) error {
		for _, q := range seqs {
			if _, err := t.Exec(`DELETE FROM queue WHERE seq=? AND device=?`, q, device); err != nil {
				return err
			}
		}
		return nil
	})
}

// AddPending lets a device that is waiting to be linked receive messages.
func (s *Store) AddPending(device string, now time.Time) error {
	_, err := s.db.Exec(`INSERT INTO pending VALUES(?,?) ON CONFLICT(device) DO UPDATE SET created=excluded.created`, device, now.Unix())
	return err
}

func (s *Store) SetPush(device, push string) error {
	_, err := s.db.Exec(`UPDATE devices SET push=? WHERE device=?`, push, device)
	return err
}

func (s *Store) Push(device string) (string, error) {
	var p string
	err := s.db.QueryRow(`SELECT push FROM devices WHERE device=?`, device).Scan(&p)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return p, err
}

var errQuota = errors.New("storage quota reached")

func (s *Store) AddBlob(id string, size int64, exp time.Time, quota int64) error {
	return s.tx(func(t *sql.Tx) error {
		var used int64
		if err := t.QueryRow(`SELECT coalesce(sum(size),0) FROM blobs`).Scan(&used); err != nil {
			return err
		}
		if used+size > quota {
			return errQuota
		}
		_, err := t.Exec(`INSERT INTO blobs VALUES(?,?,?)`, id, size, exp.Unix())
		return err
	})
}

func (s *Store) BlobLive(id string, now time.Time) (bool, error) {
	var n int
	err := s.db.QueryRow(`SELECT count(*) FROM blobs WHERE id=? AND expires>?`, id, now.Unix()).Scan(&n)
	return n > 0, err
}

// Expire deletes old queue entries and returns blob ids whose files must go.
func (s *Store) Expire(now time.Time, ttl time.Duration) (blobs []string, err error) {
	err = s.tx(func(t *sql.Tx) error {
		if _, err := t.Exec(`DELETE FROM queue WHERE created<=?`, now.Add(-ttl).Unix()); err != nil {
			return err
		}
		// Forget devices that began linking but never joined an account.
		if _, err := t.Exec(`DELETE FROM pending WHERE created<=?`, now.Add(-time.Hour).Unix()); err != nil {
			return err
		}
		for _, tbl := range []string{"otks", "fallback", "queue"} {
			if _, err := t.Exec(`DELETE FROM ` + tbl + ` WHERE device NOT IN (SELECT device FROM devices) AND device NOT IN (SELECT device FROM pending)`); err != nil {
				return err
			}
		}
		rows, err := t.Query(`DELETE FROM blobs WHERE expires<=? RETURNING id`, now.Unix())
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				return err
			}
			blobs = append(blobs, id)
		}
		return rows.Err()
	})
	if err == nil {
		// Shrink the write-ahead log so deleted ciphertext does not linger in it.
		_, err = s.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
	}
	return
}

func (s *Store) Meta(k string) (string, error) {
	var v string
	err := s.db.QueryRow(`SELECT v FROM meta WHERE k=?`, k).Scan(&v)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return v, err
}

func (s *Store) SetMeta(k, v string) error {
	_, err := s.db.Exec(`INSERT INTO meta VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v`, k, v)
	return err
}
