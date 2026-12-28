package main

import (
	"database/sql"
	"errors"
	"log"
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
CREATE TABLE IF NOT EXISTS banned(uid TEXT PRIMARY KEY) WITHOUT ROWID;
-- How much waits for each device, kept by triggers so that limits cost nothing to check.
CREATE TABLE IF NOT EXISTS usage(device TEXT PRIMARY KEY, n INTEGER NOT NULL, bytes INTEGER NOT NULL) WITHOUT ROWID;
CREATE TRIGGER IF NOT EXISTS queue_in AFTER INSERT ON queue BEGIN
  INSERT INTO usage VALUES(NEW.device,1,length(NEW.body)) ON CONFLICT(device) DO UPDATE SET n=n+1, bytes=bytes+excluded.bytes;
END;
CREATE TRIGGER IF NOT EXISTS queue_out AFTER DELETE ON queue BEGIN
  UPDATE usage SET n=n-1, bytes=bytes-length(OLD.body) WHERE device=OLD.device;
  DELETE FROM usage WHERE device=OLD.device AND n<=0;
END;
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
	// Lets sweeps hand space back to the disk. Turning it on takes one rewrite.
	var vacuum int
	if err := db.QueryRow(`PRAGMA auto_vacuum`).Scan(&vacuum); err == nil && vacuum != 2 {
		if _, err := db.Exec(`PRAGMA auto_vacuum=INCREMENTAL; VACUUM`); err != nil {
			log.Printf("vacuum: %v", err) // Not worth refusing to start over.
		}
	}
	if _, err := db.Exec(schema); err != nil {
		db.Close()
		return nil, err
	}
	s := &Store{db}
	// Counted afresh, for a queue from before there was a count.
	if err := s.tx(func(t *sql.Tx) error {
		_, err := t.Exec(`DELETE FROM usage; INSERT INTO usage SELECT device,count(*),sum(length(body)) FROM queue GROUP BY device`)
		return err
	}); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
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

var (
	errStale  = errors.New("stale device list")
	errBanned = errors.New("removed by the operator")
)

// Ban deletes an account and keeps it from being made again.
func (s *Store) Ban(uid string) error {
	if _, err := s.db.Exec(`INSERT OR IGNORE INTO banned VALUES(?)`, uid); err != nil {
		return err
	}
	_, err := s.DeleteUser(uid)
	return err
}

func (s *Store) Unban(uid string) error {
	_, err := s.db.Exec(`DELETE FROM banned WHERE uid=?`, uid)
	return err
}

// PutList replaces a user's signed device list and forgets devices it drops.
// It returns the removed device ids.
func (s *Store) PutList(uid, list, sig string, ver int64, devices []string) (removed []string, err error) {
	err = s.tx(func(t *sql.Tx) error {
		var banned int
		if err := t.QueryRow(`SELECT count(*) FROM banned WHERE uid=?`, uid).Scan(&banned); err != nil {
			return err
		}
		if banned > 0 {
			return errBanned
		}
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
	Age  int64  `json:"a"` // seconds it waited here
}

const (
	maxQueued      = 20000
	maxQueuedBytes = 64 << 20
	maxBatchBytes  = 256 << 10 // small enough to arrive in time on a slow phone
)

// Enqueue stores envelopes. A device that is full, or that allow turns down, is
// reported in full and the others still get theirs. The queue never records who
// sent what, so allow is where the caller limits a sender.
func (s *Store) Enqueue(items map[string][]string, now time.Time, quota int64, allow func(owner, device string, n, bytes int) bool) (stored map[string]bool, unknown, full []string, err error) {
	stored = map[string]bool{}
	err = s.tx(func(t *sql.Tx) error {
		var total int64
		if err := t.QueryRow(`SELECT coalesce(sum(bytes),0) FROM usage`).Scan(&total); err != nil {
			return err
		}
		for dev, bodies := range items {
			var owner sql.NullString
			var waiting bool
			var n, used int
			if err := t.QueryRow(`SELECT (SELECT uid FROM devices WHERE device=?1), EXISTS(SELECT 1 FROM pending WHERE device=?1), coalesce((SELECT n FROM usage WHERE device=?1),0), coalesce((SELECT bytes FROM usage WHERE device=?1),0)`, dev).Scan(&owner, &waiting, &n, &used); err != nil {
				return err
			}
			if !owner.Valid && !waiting {
				unknown = append(unknown, dev)
				continue
			}
			size := 0
			for _, b := range bodies {
				size += len(b)
			}
			if n+len(bodies) > maxQueued || used+size > maxQueuedBytes || total+int64(size) > quota || !allow(owner.String, dev, len(bodies), size) {
				full = append(full, dev)
				continue
			}
			for _, b := range bodies {
				if _, err := t.Exec(`INSERT INTO queue(device,body,created) VALUES(?,?,?)`, dev, b, now.Unix()); err != nil {
					return err
				}
			}
			total += int64(size)
			stored[dev] = true
		}
		return nil
	})
	return
}

func (s *Store) Pending(device string, after int64, limit int) ([]Queued, error) {
	rows, err := s.db.Query(`SELECT seq,body,max(0,unixepoch()-created) FROM queue WHERE device=? AND seq>? ORDER BY seq LIMIT ?`, device, after, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Queued
	size := 0
	for rows.Next() {
		var q Queued
		if err := rows.Scan(&q.Seq, &q.Body, &q.Age); err != nil {
			return nil, err
		}
		if size += len(q.Body); size > maxBatchBytes && len(out) > 0 {
			break
		}
		out = append(out, q)
	}
	return out, rows.Err()
}

// Small lists messages that are short enough to travel between phones.
func (s *Store) Small(device string, after int64, size, limit int) (out []Queued, err error) {
	rows, err := s.db.Query(`SELECT seq,body FROM queue WHERE device=? AND seq>? AND length(body)<=? ORDER BY seq LIMIT ?`, device, after, size, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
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

// Waiting reports whether a device has asked to be linked.
func (s *Store) Waiting(device string) bool {
	var n int
	return s.db.QueryRow(`SELECT count(*) FROM pending WHERE device=?`, device).Scan(&n) == nil && n > 0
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

func (s *Store) BlobBytes() (n int64, err error) {
	err = s.db.QueryRow(`SELECT coalesce(sum(size),0) FROM blobs`).Scan(&n)
	return
}

func (s *Store) BlobLive(id string, now time.Time) (bool, error) {
	var n int
	err := s.db.QueryRow(`SELECT count(*) FROM blobs WHERE id=? AND expires>?`, id, now.Unix()).Scan(&n)
	return n > 0, err
}

// Expired lists blobs whose time is up. Their rows go after their files, so a
// crash in between leaves nothing behind that nobody remembers.
func (s *Store) Expired(now time.Time) (blobs []string, err error) {
	return s.ids(`SELECT id FROM blobs WHERE expires<=?`, now.Unix())
}

func (s *Store) DropBlob(id string) error {
	_, err := s.db.Exec(`DELETE FROM blobs WHERE id=?`, id)
	return err
}

func (s *Store) Blobs() (map[string]bool, error) {
	l, err := s.ids(`SELECT id FROM blobs`)
	m := make(map[string]bool, len(l))
	for _, id := range l {
		m[id] = true
	}
	return m, err
}

func (s *Store) ids(q string, args ...any) (out []string, err error) {
	rows, err := s.db.Query(q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// Expire deletes old queue entries and gives their space back to the disk.
func (s *Store) Expire(now time.Time, ttl time.Duration) error {
	err := s.tx(func(t *sql.Tx) error {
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
		return nil
	})
	if err != nil {
		return err
	}
	// Shrink the write-ahead log so deleted ciphertext does not linger in it.
	_, err = s.db.Exec(`PRAGMA incremental_vacuum; PRAGMA wal_checkpoint(TRUNCATE)`)
	return err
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
