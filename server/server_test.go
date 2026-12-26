package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

type dev struct {
	id  string
	key ed25519.PrivateKey
}

func newKey() dev {
	pub, priv, _ := ed25519.GenerateKey(nil)
	return dev{b64.EncodeToString(pub), priv}
}
func (d dev) sign(m string) string { return b64.EncodeToString(ed25519.Sign(d.key, []byte(m))) }

type conn struct {
	t  *testing.T
	ws *websocket.Conn
	d  dev
	n  int64
	in []frame // unsolicited frames
	ID string  // uid from ready
}

func start(t *testing.T, mod func(*Config)) (*Server, *httptest.Server) {
	t.Helper()
	cfg := Config{DataDir: t.TempDir(), QueueTTL: 14 * 24 * time.Hour, MaxBlob: 1 << 20, BlobQuota: 3 << 20, QueueQuota: 1 << 30}
	if mod != nil {
		mod(&cfg)
	}
	s, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	h := httptest.NewServer(s.Handler())
	t.Cleanup(func() { h.Close(); s.hub.closeAll(); time.Sleep(20 * time.Millisecond); s.Close() })
	return s, h
}

func dial(t *testing.T, h *httptest.Server, d dev) *conn {
	t.Helper()
	ws, _, err := websocket.Dial(context.Background(), h.URL+"/ws", nil)
	if err != nil {
		t.Fatal(err)
	}
	ws.SetReadLimit(-1)
	c := &conn{t: t, ws: ws, d: d}
	ch := c.read()
	c.write(frame{T: "auth", Device: d.id, Sig: d.sign("tacitly-auth-v1|" + ch.Nonce)})
	r := c.read()
	if r.T != "ready" {
		t.Fatalf("not ready: %+v", r)
	}
	c.ID = r.UID
	t.Cleanup(func() { ws.CloseNow() })
	return c
}

func (c *conn) write(f frame) {
	b, _ := json.Marshal(f)
	if err := c.ws.Write(context.Background(), websocket.MessageText, b); err != nil {
		c.t.Fatal(err)
	}
}
func (c *conn) tryRead(d time.Duration) (f frame, err error) {
	ctx, cancel := context.WithTimeout(context.Background(), d)
	defer cancel()
	_, b, err := c.ws.Read(ctx)
	if err == nil {
		err = json.Unmarshal(b, &f)
	}
	return
}
func (c *conn) read() frame {
	c.t.Helper()
	f, err := c.tryRead(3 * time.Second)
	if err != nil {
		c.t.Fatal(err)
	}
	return f
}
func (c *conn) req(f frame) frame {
	c.t.Helper()
	c.n++
	f.ID = c.n
	c.write(f)
	for {
		r := c.read()
		if r.ID == c.n {
			return r
		}
		c.in = append(c.in, r)
	}
}
func (c *conn) msgs() []Queued {
	c.t.Helper()
	for {
		var f frame
		if len(c.in) > 0 {
			f, c.in = c.in[0], c.in[1:]
		} else {
			f = c.read()
		}
		if f.T == "msgs" {
			return f.Msgs
		}
	}
}
func (c *conn) publish(user dev, ver int, code string, ds ...dev) frame {
	c.t.Helper()
	var l []string
	for _, d := range ds {
		l = append(l, fmt.Sprintf(`{"id":%q}`, d.id))
	}
	list := fmt.Sprintf(`{"v":1,"uid":%q,"ver":%d,"devices":[%s]}`, user.id, ver, strings.Join(l, ","))
	return c.req(frame{T: "put_list", List: list, Sig: user.sign("tacitly-list-v1|" + list), Code: code})
}

func ok(t *testing.T, f frame) frame {
	t.Helper()
	if f.Err != "" {
		t.Fatalf("unexpected error %q", f.Err)
	}
	return f
}
func wantErr(t *testing.T, f frame, e string) {
	t.Helper()
	if f.Err != e {
		t.Fatalf("want error %q, got %+v", e, f)
	}
}

func TestAuthRejectsWrongKey(t *testing.T) {
	_, h := start(t, nil)
	ws, _, err := websocket.Dial(context.Background(), h.URL+"/ws", nil)
	if err != nil {
		t.Fatal(err)
	}
	c := &conn{t: t, ws: ws}
	ch := c.read()
	c.write(frame{T: "auth", Device: newKey().id, Sig: newKey().sign("tacitly-auth-v1|" + ch.Nonce)})
	if r := c.read(); r.Err != "auth" {
		t.Fatalf("got %+v", r)
	}
}

func TestQueueSurvivesUntilAck(t *testing.T) {
	s, h := start(t, nil)
	ua, ub, a, b := newKey(), newKey(), newKey(), newKey()
	ca := dial(t, h, a)
	wantErr(t, ca.req(frame{T: "send", To: []envelope{{b.id, "x"}}}), "not_linked")
	ok(t, ca.publish(ua, 1, "", a))
	cb := dial(t, h, b)
	ok(t, cb.publish(ub, 1, "", b))
	cb.ws.CloseNow()

	for i := range 250 { // more than two batches
		ok(t, ca.req(frame{T: "send", To: []envelope{{b.id, fmt.Sprint(i)}}}))
	}
	cb = dial(t, h, b)
	first := cb.msgs()
	cb.ws.CloseNow() // never acknowledged, so it must come again

	cb = dial(t, h, b)
	next := 0
	for next < 250 {
		q := cb.msgs()
		if next == 0 && q[0].Body != first[0].Body {
			t.Fatal("unacked messages were lost")
		}
		var seqs []int64
		for _, m := range q {
			if m.Body != fmt.Sprint(next) {
				t.Fatalf("want %d got %s", next, m.Body)
			}
			next++
			seqs = append(seqs, m.Seq)
		}
		cb.write(frame{T: "ack", Seqs: seqs})
	}
	ok(t, cb.req(frame{T: "ping"}))
	var n int
	_ = s.store.db.QueryRow(`SELECT count(*) FROM queue`).Scan(&n)
	if n != 0 {
		t.Fatalf("%d messages left after delivery", n)
	}
	if u := ok(t, ca.req(frame{T: "send", To: []envelope{{newKey().id, "x"}}})).Unknown; len(u) != 1 {
		t.Fatal("unknown device not reported")
	}
}

func TestCannotAckOthersMessages(t *testing.T) {
	s, h := start(t, nil)
	u, a, b := newKey(), newKey(), newKey()
	ca := dial(t, h, a)
	ok(t, ca.publish(u, 1, "", a, b))
	ok(t, ca.req(frame{T: "send", To: []envelope{{b.id, "x"}}}))
	ca.write(frame{T: "ack", Seqs: []int64{1}})
	ok(t, ca.req(frame{T: "ping"}))
	if q, _ := s.store.Pending(b.id, 0, 10); len(q) != 1 {
		t.Fatal("another device's message was deleted")
	}
}

func TestOneTimeKeysAreSingleUse(t *testing.T) {
	_, h := start(t, nil)
	u, a := newKey(), newKey()
	c := dial(t, h, a)
	ok(t, c.publish(u, 1, "", a))
	k := func(s string) SignedKey { return SignedKey{s, a.sign("tacitly-otk-v1|" + s)} }
	wantErr(t, c.req(frame{T: "put_keys", OTKs: []SignedKey{{"k", newKey().sign("tacitly-otk-v1|k")}}}), "bad_key")
	fb := k("fallback")
	if n := *ok(t, c.req(frame{T: "put_keys", OTKs: []SignedKey{k("one"), k("two")}, Fallback: &fb})).Count; n != 2 {
		t.Fatalf("count %d", n)
	}
	seen := map[string]int{}
	for range 4 {
		seen[ok(t, c.req(frame{T: "claim", Device: a.id})).Key.Key]++
	}
	if seen["one"] != 1 || seen["two"] != 1 || seen["fallback"] != 2 {
		t.Fatalf("%v", seen)
	}
}

func TestDeviceListRules(t *testing.T) {
	_, h := start(t, func(c *Config) { c.JoinCode = "friends" })
	u, a, b := newKey(), newKey(), newKey()
	ca := dial(t, h, a)
	wantErr(t, ca.publish(u, 1, "wrong", a), "join_code")
	ok(t, ca.publish(u, 1, "friends", a))
	ok(t, ca.publish(u, 2, "", a, b))
	wantErr(t, ca.publish(u, 1, "", a), "stale")
	wantErr(t, ca.publish(u, 2, "", a), "stale")
	wantErr(t, ca.publish(u, 3, "", b), "bad_list")

	cb := dial(t, h, b)
	if cb.ID != u.id {
		t.Fatal("linked device not recognised")
	}
	ok(t, ca.publish(u, 3, "", a)) // revoke b
	if _, err := cb.tryRead(2 * time.Second); err == nil {
		t.Fatal("revoked device still connected")
	}
	if cb = dial(t, h, b); cb.ID != "" {
		t.Fatal("revoked device still linked")
	}

	other, x := newKey(), newKey()
	cx := dial(t, h, x)
	wantErr(t, cx.publish(other, 1, "friends", x, a), "bad_list") // stealing a's device
	list := `{"v":1,"uid":"` + u.id + `","ver":9,"devices":[{"id":"` + x.id + `"}]}`
	wantErr(t, cx.req(frame{T: "put_list", List: list, Sig: other.sign("tacitly-list-v1|" + list)}), "bad_signature")
}

func TestLinkingDeviceReceivesBeforeJoining(t *testing.T) {
	_, h := start(t, nil)
	u, a, web := newKey(), newKey(), newKey()
	ca, cw := dial(t, h, a), dial(t, h, web)
	ok(t, ca.publish(u, 1, "", a))
	ok(t, cw.req(frame{T: "wait"}))
	ok(t, ca.req(frame{T: "send", To: []envelope{{web.id, "link"}}}))
	if m := cw.msgs(); m[0].Body != "link" {
		t.Fatal(m)
	}
	wantErr(t, cw.req(frame{T: "send", To: []envelope{{a.id, "x"}}}), "not_linked")
	// Once the phone lists it, the same connection counts as a member.
	ok(t, ca.publish(u, 2, "", a, web))
	ok(t, cw.req(frame{T: "send", To: []envelope{{a.id, "x"}}}))
}

func TestExpiryAndDeletion(t *testing.T) {
	s, h := start(t, nil)
	u, a, b := newKey(), newKey(), newKey()
	c := dial(t, h, a)
	ok(t, c.publish(u, 1, "", a, b))
	ok(t, c.req(frame{T: "send", To: []envelope{{b.id, "x"}}}))
	id := upload(t, h, ok(t, c.req(frame{T: "upload"})).Token, []byte("cipher"), "", 200)
	if err := s.sweep(time.Now().Add(13 * 24 * time.Hour)); err != nil {
		t.Fatal(err)
	}
	if q, _ := s.store.Pending(b.id, 0, 10); len(q) != 1 {
		t.Fatal("expired too early")
	}
	if err := s.sweep(time.Now().Add(14*24*time.Hour + time.Minute)); err != nil {
		t.Fatal(err)
	}
	if q, _ := s.store.Pending(b.id, 0, 10); len(q) != 0 {
		t.Fatal("message kept past 14 days")
	}
	if _, err := os.Stat(s.blobPath(id)); !os.IsNotExist(err) {
		t.Fatal("file kept past 14 days")
	}
	wantErr(t, c.req(frame{T: "delete_account", Sig: a.sign("tacitly-delete-v1|" + u.id)}), "auth")
	ok(t, c.req(frame{T: "delete_account", Sig: u.sign("tacitly-delete-v1|" + u.id)}))
	for _, tb := range []string{"users", "devices", "queue", "otks"} {
		var n int
		_ = s.store.db.QueryRow(`SELECT count(*) FROM ` + tb).Scan(&n)
		if n != 0 {
			t.Fatalf("%s still has %d rows", tb, n)
		}
	}
}

func upload(t *testing.T, h *httptest.Server, token string, body []byte, ttl string, want int) string {
	t.Helper()
	r, _ := http.NewRequest("PUT", h.URL+"/blob", bytes.NewReader(body))
	r.Header.Set("X-Token", token)
	r.Header.Set("X-Ttl", ttl)
	res, err := http.DefaultClient.Do(r)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	b, _ := io.ReadAll(res.Body)
	if res.StatusCode != want {
		t.Fatalf("want %d got %d %s", want, res.StatusCode, b)
	}
	return string(b)
}

func TestBlobs(t *testing.T) {
	_, h := start(t, nil)
	u, a := newKey(), newKey()
	c := dial(t, h, a)
	ok(t, c.publish(u, 1, "", a))
	tok := func() string { return ok(t, c.req(frame{T: "upload"})).Token }
	tk := tok()
	id := upload(t, h, tk, []byte("secret"), "60", 200)
	upload(t, h, tk, []byte("again"), "", 403)
	upload(t, h, "nope", []byte("x"), "", 403)
	upload(t, h, tok(), make([]byte, 1<<20+1), "", 413)
	for range 2 {
		upload(t, h, tok(), make([]byte, 1<<20), "", 200)
	}
	upload(t, h, tok(), make([]byte, 1<<20), "", 507)
	r, _ := http.Get(h.URL + "/blob/" + id)
	b, _ := io.ReadAll(r.Body)
	r.Body.Close()
	if string(b) != "secret" {
		t.Fatalf("%q", b)
	}
	if r, _ := http.Get(h.URL + "/blob/..%2F..%2Ftacitly.db"); r.StatusCode != 404 {
		t.Fatal("path traversal")
	}
}

func TestPushGuards(t *testing.T) {
	for _, a := range []string{"127.0.0.1", "10.0.0.1", "169.254.169.254", "::1", "fd00::1", "::ffff:192.168.1.1", "100.64.1.1", "0.0.0.0"} {
		if publicAddr(netip.MustParseAddr(a)) {
			t.Errorf("%s allowed", a)
		}
	}
	if !publicAddr(netip.MustParseAddr("1.1.1.1")) {
		t.Error("public address refused")
	}
	if checkSubscription(`{"endpoint":"http://x.example/a","keys":{"auth":"a","p256dh":"b"}}`) == nil {
		t.Error("plain http accepted")
	}
	if _, err := safeClient().Get("https://127.0.0.1:1/"); err == nil || !strings.Contains(err.Error(), "not allowed") {
		t.Errorf("loopback not blocked: %v", err)
	}
}

func TestTurnCredentials(t *testing.T) {
	_, h := start(t, func(c *Config) { c.TurnSecret = "s"; c.TurnURLs = []string{"turn:x:3478"} })
	d := newKey()
	c := dial(t, h, d)
	for _, r := range []frame{{T: "ice"}, {T: "claim", Device: d.id}} {
		if e := c.req(r).Err; e != "not_linked" {
			t.Fatalf("stranger got %s: %q", r.T, e)
		}
	}
	ok(t, c.publish(newKey(), 1, "", d))
	i := ok(t, c.req(frame{T: "ice"})).Ice
	if len(i) != 1 || i[0].Cred == "" || !strings.Contains(i[0].User, ":") {
		t.Fatalf("%+v", i)
	}
}

func TestJoinCodeCheck(t *testing.T) {
	ask := func(h *httptest.Server, code string) int {
		r, err := http.Post(h.URL+"/join", "text/plain", strings.NewReader(code))
		if err != nil {
			t.Fatal(err)
		}
		r.Body.Close()
		return r.StatusCode
	}
	_, open := start(t, nil)
	if got := ask(open, ""); got != 204 {
		t.Fatalf("no code set: %d", got)
	}
	_, h := start(t, func(c *Config) { c.JoinCode = "friends" })
	for i := 0; i < 20; i++ { // Asking whether one is needed is not a guess.
		if got := ask(h, ""); got != 403 {
			t.Fatalf("empty: %d", got)
		}
	}
	if got := ask(h, "friends"); got != 204 {
		t.Fatalf("right: %d", got)
	}
	for i := 0; i < 10; i++ {
		if got := ask(h, "wrong"); got != 403 {
			t.Fatalf("wrong %d: %d", i, got)
		}
	}
	// Out of guesses, so the right code must look no different, on either path.
	if a, b := ask(h, "wrong"), ask(h, "friends"); a != 429 || b != 429 {
		t.Fatalf("after ten: %d %d", a, b)
	}
	u, d := newKey(), newKey()
	wantErr(t, dial(t, h, d).publish(u, 1, "friends", d), "rate")
}
