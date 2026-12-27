package main

import (
	"context"
	"database/sql"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

// Each test here is something one visitor or member could do to everyone else.

func (s *Server) forget() { s.limits.mu.Lock(); clear(s.limits.m); s.limits.mu.Unlock() }

func TestMadeUpAcksNeverReachTheDatabase(t *testing.T) {
	c := &client{flight: map[int64]int64{}, next: 1000}
	q := []Queued{{Seq: 7}, {Seq: 9}}
	c.number(q)
	if q[0].Seq != 1001 || q[1].Seq != 1002 {
		t.Fatalf("queue numbers are visible: %v", q)
	}
	if got := c.landed([]int64{1, 7, 9, 5000}); got != nil {
		t.Fatalf("made-up acks matched %v", got)
	}
	if got := c.landed([]int64{1001, 1001, 1002}); len(got) != 2 || got[0] != 7 {
		t.Fatalf("%v", got)
	}
	if len(c.flight) != 0 {
		t.Fatal("acknowledged messages are still remembered")
	}
}

func TestOneFullDeviceDoesNotStopTheOthers(t *testing.T) {
	s, h := start(t, nil)
	a, b, x := newKey(), newKey(), newKey()
	ca := dial(t, h, a)
	ok(t, ca.publish(newKey(), 1, "", a))
	ok(t, dial(t, h, b).publish(newKey(), 1, "", b))
	cx := dial(t, h, x)
	ok(t, cx.publish(newKey(), 1, "", x))
	cx.ws.CloseNow()
	if _, err := s.store.db.Exec(`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<?) INSERT INTO queue(device,body,created) SELECT ?,'x',0 FROM n`, maxQueued, x.id); err != nil {
		t.Fatal(err)
	}
	r := ok(t, ca.req(frame{T: "send", To: []envelope{{x.id, "hi"}, {b.id, "hi"}}}))
	if len(r.Full) != 1 || r.Full[0] != x.id {
		t.Fatalf("%+v", r)
	}
	if q, _ := s.store.Pending(b.id, 0, 10); len(q) != 1 {
		t.Fatal("the other device got nothing")
	}
}

func TestOnePersonCannotFillAnothersQueue(t *testing.T) {
	s, h := start(t, nil)
	a, b := newKey(), newKey()
	ca := dial(t, h, a)
	ok(t, ca.publish(newKey(), 1, "", a))
	cb := dial(t, h, b)
	ok(t, cb.publish(newKey(), 1, "", b))
	cb.ws.CloseNow()
	big, full := strings.Repeat("x", maxEnvelope), 0
	for range 40 {
		var to []envelope
		for range 8 {
			to = append(to, envelope{b.id, big})
		}
		full += len(ok(t, ca.req(frame{T: "send", To: to})).Full)
	}
	var n int
	_ = s.store.db.QueryRow(`SELECT bytes FROM usage WHERE device=?`, b.id).Scan(&n)
	if full == 0 || n > 16<<20 {
		t.Fatalf("one sender left %d MB, refused %d times", n>>20, full)
	}
}

func TestBatchesFitASlowConnection(t *testing.T) {
	s, h := start(t, nil)
	a, b := newKey(), newKey()
	ca := dial(t, h, a)
	ok(t, ca.publish(newKey(), 1, "", a, b))
	body := strings.Repeat("x", 90<<10)
	for range 6 {
		ok(t, ca.req(frame{T: "send", To: []envelope{{b.id, body}}}))
	}
	cb, got := dial(t, h, b), 0
	for got < 6 {
		q, size, seqs := cb.msgs(), 0, []int64{}
		for _, m := range q {
			size += len(m.Body)
			seqs = append(seqs, m.Seq)
		}
		if got += len(q); size > maxBatchBytes {
			t.Fatalf("one frame carried %d KB", size>>10)
		}
		cb.write(frame{T: "ack", Seqs: seqs})
	}
	ok(t, cb.req(frame{T: "ping"}))
	var n int
	_ = s.store.db.QueryRow(`SELECT count(*) FROM usage`).Scan(&n)
	if n != 0 {
		t.Fatal("usage is not counted down")
	}
}

func TestClaimLimits(t *testing.T) {
	s, h := start(t, nil)
	u, a, victim := newKey(), newKey(), newKey()
	c := dial(t, h, a)
	ok(t, c.publish(u, 1, "", a))
	cv := dial(t, h, victim)
	ok(t, cv.publish(newKey(), 1, "", victim))
	k := SignedKey{"fb", victim.sign("tacitly-otk-v1|fb")}
	ok(t, cv.req(frame{T: "put_keys", Fallback: &k}))
	before := len(s.limits.m)
	wantErr(t, c.req(frame{T: "claim", Device: strings.Repeat("x", 30<<10)}), "not_found")
	if len(s.limits.m) != before {
		t.Fatal("a made-up device is remembered")
	}
	// Ten in all, whichever of the account's devices asks.
	won := 0
	for i := range 12 {
		if i == 6 {
			d := newKey()
			ok(t, c.publish(u, 2, "", a, d))
			c = dial(t, h, d)
		}
		if c.req(frame{T: "claim", Device: victim.id}).Err == "" {
			won++
		}
	}
	if won != 10 {
		t.Fatalf("%d keys taken", won)
	}
}

func TestStrangersGetLittle(t *testing.T) {
	s, h := start(t, nil)
	d := newKey()
	c := dial(t, h, d)
	k := SignedKey{"one", d.sign("tacitly-otk-v1|one")}
	wantErr(t, c.req(frame{T: "put_keys", OTKs: []SignedKey{k}}), "not_linked")
	ok(t, c.req(frame{T: "wait"}))
	ok(t, c.req(frame{T: "put_keys", OTKs: []SignedKey{k}}))
	_ = c.ws.Write(context.Background(), websocket.MessageText, make([]byte, smallFrame+1))
	if _, err := c.tryRead(2 * time.Second); err == nil {
		t.Fatal("a stranger may send large frames")
	}
	// A member may, once there is an account.
	m := newKey()
	cm := dial(t, h, m)
	ok(t, cm.publish(newKey(), 1, "", m))
	ok(t, cm.req(frame{T: "send", To: []envelope{{m.id, strings.Repeat("x", 90<<10)}}}))

	open := 0
	for range maxConnsPerIP + 5 {
		s.forget()
		ws, _, err := websocket.Dial(context.Background(), h.URL+"/ws", nil)
		if err == nil {
			open++
			defer ws.CloseNow()
		}
	}
	if open > maxConnsPerIP {
		t.Fatalf("%d connections from one address", open)
	}
}

func TestUploadsReserveTheirRoomFirst(t *testing.T) {
	s, h := start(t, nil)
	a := newKey()
	c := dial(t, h, a)
	ok(t, c.publish(newKey(), 1, "", a))
	// Three that never finish use up a 3 MB quota without 3 MB on disk.
	for range 3 {
		pr, pw := io.Pipe()
		defer pw.Close()
		r, _ := http.NewRequest("PUT", h.URL+"/blob", pr)
		r.ContentLength = 1 << 20
		r.Header.Set("X-Token", ok(t, c.req(frame{T: "upload"})).Token)
		go func() {
			if res, err := http.DefaultClient.Do(r); err == nil {
				res.Body.Close()
			}
		}()
		_, _ = pw.Write([]byte("x"))
	}
	for i := 0; ; i++ {
		s.mu.Lock()
		n := s.incoming
		s.mu.Unlock()
		if n == 3<<20 {
			break
		}
		if i > 100 {
			t.Fatalf("%d reserved", n)
		}
		time.Sleep(10 * time.Millisecond)
	}
	upload(t, h, ok(t, c.req(frame{T: "upload"})).Token, []byte("more"), "", 507)
}

func TestSweepRemovesForgottenFiles(t *testing.T) {
	s, _ := start(t, nil)
	p := s.blobPath(randToken())
	if err := os.WriteFile(p, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := s.sweep(time.Now()); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(p); err != nil {
		t.Fatal("removed a file that may still be arriving")
	}
	_ = s.sweep(time.Now().Add(7 * time.Hour))
	if _, err := os.Stat(p); !os.IsNotExist(err) {
		t.Fatal("forgotten file kept")
	}
}

func TestSilentPushServiceDelaysNobodyElse(t *testing.T) {
	s, _ := start(t, nil)
	l, err := net.Listen("tcp", "127.0.0.1:0") // accepts, then says nothing
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	s.push.http = &http.Client{Timeout: 3 * time.Second}
	sub := fmt.Sprintf(`{"endpoint":"https://%s/","keys":{"auth":"AAAAAAAAAAAAAAAAAAAAAA","p256dh":"BNcRdreALRFXTkOOUHK1EtK2wtaz5Ry4YfYCA_0QTpQtUbVlUls0VJXg7A8u-Ts1XbjhazAkj7I99e8QcYP7DkM"}}`, l.Addr())
	if _, err := s.store.db.Exec(`INSERT INTO devices VALUES('bad','u',?)`, sub); err != nil {
		t.Fatal(err)
	}
	for range 500 {
		s.push.wake("bad", true)
	}
	s.push.mu.Lock()
	n := len(s.push.slots)
	s.push.mu.Unlock()
	if n > 1 {
		t.Fatalf("one device holds %d of %d slots", n, cap(s.push.slots))
	}
}

func TestRemovedByTheOperator(t *testing.T) {
	s, h := start(t, nil)
	u, a := newKey(), newKey()
	ok(t, dial(t, h, a).publish(u, 1, "", a))
	if err := s.store.Ban(u.id); err != nil {
		t.Fatal(err)
	}
	c := dial(t, h, a)
	if c.ID != "" {
		t.Fatal("still linked")
	}
	wantErr(t, c.publish(u, 2, "", a), "removed")
	if err := s.store.Unban(u.id); err != nil {
		t.Fatal(err)
	}
	ok(t, c.publish(u, 3, "", a))
}

func TestOldDatabaseIsUpgradedAndShrinks(t *testing.T) {
	dir := t.TempDir()
	db, err := sql.Open("sqlite", "file:"+filepath.Join(dir, "tacitly.db"))
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`CREATE TABLE queue(seq INTEGER PRIMARY KEY AUTOINCREMENT, device TEXT NOT NULL, body TEXT NOT NULL, created INTEGER NOT NULL)`,
		`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<2000) INSERT INTO queue(device,body,created) SELECT 'd',hex(randomblob(2000)),1 FROM n`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	db.Close()
	s, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	var n, bytes int
	if err := s.db.QueryRow(`SELECT n,bytes FROM usage WHERE device='d'`).Scan(&n, &bytes); err != nil || n != 2000 || bytes != 8000000 {
		t.Fatalf("%d %d %v", n, bytes, err)
	}
	if err := s.Expire(time.Now(), time.Hour); err != nil {
		t.Fatal(err)
	}
	if st, _ := os.Stat(filepath.Join(dir, "tacitly.db")); st.Size() > 1<<20 {
		t.Fatalf("still %d KB after everything was deleted", st.Size()>>10)
	}
}

func TestIPv6LinesCountOnce(t *testing.T) {
	for in, want := range map[string]string{"2001:db8:1:2:3::4": "2001:db8:1:2::/64", "::ffff:1.2.3.4": "1.2.3.4", "1.2.3.4": "1.2.3.4", "junk": "junk"} {
		if got := subnet(in); got != want {
			t.Errorf("%s: %s", in, got)
		}
	}
}

func TestVisitorsLeaveRoomForMembers(t *testing.T) {
	s, h := start(t, nil)
	a := newKey()
	ok(t, dial(t, h, a).publish(newKey(), 1, "", a))
	b := newKey()
	cb := dial(t, h, b)
	for range maxIdle - 1 {
		if !s.hub.sit(&client{}) {
			t.Fatal("no room yet")
		}
	}
	ws, _, err := websocket.Dial(context.Background(), h.URL+"/ws", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ws.CloseNow()
	x := newKey()
	c := &conn{t: t, ws: ws, d: x}
	c.write(frame{T: "auth", Device: x.id, Sig: x.sign("tacitly-auth-v1|" + c.read().Nonce)})
	if r := c.read(); r.Err != "busy" {
		t.Fatalf("one visitor too many: %+v", r)
	}
	dial(t, h, a) // A member still gets in,
	ok(t, cb.publish(newKey(), 1, "", b))
	ok(t, cb.req(frame{T: "ping"})) // and becoming one gives the place back.
	dial(t, h, newKey())
}

func TestOneNetworkCannotTakeEveryPlace(t *testing.T) {
	h := &hub{conns: map[string]int{}}
	in := 0
	for i := range 400 {
		if h.enter(subnet(fmt.Sprintf("2001:db8:1:%x::1", i))) {
			in++
		}
	}
	if in != maxConnsPerNet || !h.enter(subnet("2001:db8:2::1")) || !h.enter("192.0.2.1") {
		t.Fatalf("%d connections from one network", in)
	}
	for i := range 400 {
		if i < in {
			h.leave(subnet(fmt.Sprintf("2001:db8:1:%x::1", i)))
		}
	}
	h.leave(subnet("2001:db8:2::1"))
	h.leave("192.0.2.1")
	if len(h.conns) != 0 || h.total != 0 {
		t.Fatalf("left behind: %v", h.conns)
	}
}
