package main

import (
	"context"
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"maps"
	"math/big"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
)

const (
	maxFrame    = 1 << 20
	smallFrame  = 32 << 10 // until a device belongs to an account
	maxDevices  = 6
	maxFanout   = 400 // 50 people, each with a few devices
	maxEnvelope = 96 << 10
	batchSize   = 100
	maxLive     = 2 << 10
	maxLiveTo   = 120 // 20 people, each with every device
)

var b64 = base64.RawURLEncoding

// frame is the single message shape used in both directions.
type frame struct {
	T  string `json:"t"`
	ID int64  `json:"id,omitempty"` // echoes the request id in replies

	Nonce  string `json:"nonce,omitempty"`
	Device string `json:"device,omitempty"`
	UID    string `json:"uid,omitempty"`
	Sig    string `json:"sig,omitempty"`
	List   string `json:"list,omitempty"`
	Code   string `json:"code,omitempty"`

	OTKs     []SignedKey `json:"otks,omitempty"`
	Fallback *SignedKey  `json:"fallback,omitempty"`
	Key      *SignedKey  `json:"key,omitempty"`
	Count    *int        `json:"count,omitempty"`

	To      []envelope `json:"to,omitempty"`
	Msgs    []Queued   `json:"msgs,omitempty"`
	Body    string     `json:"b,omitempty"` // of a live frame
	Tickets []string   `json:"tickets,omitempty"`
	Seqs    []int64    `json:"seqs,omitempty"`
	Unknown []string   `json:"unknown,omitempty"`
	Full    []string   `json:"full,omitempty"` // try these devices again later
	Wake    string     `json:"wake,omitempty"`

	Push  string `json:"push,omitempty"`
	Vapid string `json:"vapid,omitempty"`
	Token string `json:"token,omitempty"`
	Ice   []ice  `json:"ice,omitempty"`
	Err   string `json:"err,omitempty"`
}

type envelope struct {
	Device string `json:"d"`
	Body   string `json:"b"`
}

type ice struct {
	URLs []string `json:"urls"`
	User string   `json:"username,omitempty"`
	Cred string   `json:"credential,omitempty"`
}

type client struct {
	device string
	uid    string // empty while waiting to be linked
	out    chan frame
	kick   context.CancelFunc
	wake   chan struct{} // new queue entries are ready
	acked  chan struct{}
	linked atomic.Bool // uid is not empty, for other goroutines

	// What was sent on this connection and not yet acknowledged. Messages are
	// numbered per connection from a random start: the queue's own numbers count
	// everyone's messages, which is nobody's business.
	mu     sync.Mutex
	next   int64
	flight map[int64]int64
}

func (c *client) number(q []Queued) {
	c.mu.Lock()
	defer c.mu.Unlock()
	for i := range q {
		c.next++
		c.flight[c.next] = q[i].Seq
		q[i].Seq = c.next
	}
}

// landed returns the queue entries behind an ack. Numbers that were never sent
// here, or were acknowledged before, cost nothing.
func (c *client) landed(nums []int64) (seqs []int64) {
	c.mu.Lock()
	defer c.mu.Unlock()
	for _, n := range nums {
		if s, ok := c.flight[n]; ok {
			delete(c.flight, n)
			seqs = append(seqs, s)
		}
	}
	return
}

func (c *client) setUID(u string) {
	c.uid = u
	c.linked.Store(u != "")
}

type hub struct {
	mu    sync.RWMutex
	m     map[string]*client
	conns map[string]int // open sockets by address
	total int
	idle  map[*client]bool // signed in, but not part of an account
}

const (
	maxConns       = 2000
	maxConnsPerIP  = 60  // a household, or a phone network sharing one address
	maxConnsPerNet = 300 // one IPv6 customer may hold many thousands of those
	maxIdle        = 300 // without an account, so they leave room for members
)

// sit gives a device without an account one of the few places for those.
func (h *hub) sit(c *client) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.idle) >= maxIdle {
		return false
	}
	h.idle[c] = true
	return true
}

func (h *hub) stand(c *client) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.idle, c)
}

func (h *hub) enter(ip string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	net := widerNet(ip)
	if h.total >= maxConns || h.conns[ip] >= maxConnsPerIP || net != "" && h.conns[net] >= maxConnsPerNet {
		return false
	}
	h.total++
	h.conns[ip]++
	if net != "" {
		h.conns[net]++
	}
	return true
}

func (h *hub) leave(ip string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.total--
	for _, k := range []string{ip, widerNet(ip)} {
		if h.conns[k]--; h.conns[k] <= 0 {
			delete(h.conns, k)
		}
	}
}

func (h *hub) all() []*client {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return slices.Collect(maps.Values(h.m))
}

func (h *hub) add(c *client) {
	h.mu.Lock()
	old := h.m[c.device]
	h.m[c.device] = c
	h.mu.Unlock()
	if old != nil {
		old.kick()
	}
}

func (h *hub) remove(c *client) {
	h.mu.Lock()
	if h.m[c.device] == c {
		delete(h.m, c.device)
	}
	h.mu.Unlock()
}

func (h *hub) get(d string) *client {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return h.m[d]
}

func (h *hub) closeAll() {
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, c := range h.m {
		c.kick()
	}
}

func (c *client) nudge() {
	select {
	case c.wake <- struct{}{}:
	default:
	}
}

func validKey(s string) (ed25519.PublicKey, bool) {
	b, err := b64.DecodeString(s)
	return b, err == nil && len(b) == ed25519.PublicKeySize && b64.EncodeToString(b) == s
}

func verify(key, msg, sig string) bool {
	k, ok := validKey(key)
	if !ok {
		return false
	}
	b, err := b64.DecodeString(sig)
	return err == nil && ed25519.Verify(k, []byte(msg), b)
}

type deviceList struct {
	V       int    `json:"v"`
	UID     string `json:"uid"`
	Ver     int64  `json:"ver"`
	Devices []struct {
		ID string `json:"id"`
	} `json:"devices"`
}

func randToken() string {
	b := make([]byte, 24)
	_, _ = rand.Read(b)
	return b64.EncodeToString(b)
}

func (s *Server) serveWS(w http.ResponseWriter, r *http.Request) {
	ip := s.clientIP(r)
	if !s.limits.allow("conn:"+ip, 60, time.Minute) {
		http.Error(w, "slow down", http.StatusTooManyRequests)
		return
	}
	if !s.hub.enter(ip) {
		http.Error(w, "busy", http.StatusServiceUnavailable)
		return
	}
	defer s.hub.leave(ip)
	ws, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		OriginPatterns:  s.cfg.AllowOrigins,
		CompressionMode: websocket.CompressionDisabled, // payloads are ciphertext
	})
	if err != nil {
		return
	}
	defer ws.CloseNow()
	ws.SetReadLimit(smallFrame)
	born := time.Now()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	write := func(f frame) error {
		b, err := json.Marshal(f)
		if err != nil {
			return err
		}
		c, done := context.WithTimeout(ctx, 20*time.Second)
		defer done()
		return ws.Write(c, websocket.MessageText, b)
	}
	read := func(d time.Duration) (f frame, err error) {
		c, done := context.WithCancel(ctx)
		defer done()
		if d > 0 {
			defer time.AfterFunc(d, done).Stop()
		}
		_, r, err := ws.Reader(c)
		if err != nil {
			return f, err
		}
		// Once started, a frame has to finish: half of one holds memory.
		defer time.AfterFunc(90*time.Second, done).Stop()
		b, err := io.ReadAll(r)
		if err != nil {
			return f, err
		}
		return f, json.Unmarshal(b, &f)
	}

	nonce := randToken()
	if write(frame{T: "challenge", Nonce: nonce}) != nil {
		return
	}
	a, err := read(15 * time.Second)
	if err != nil || a.T != "auth" || !verify(a.Device, "tacitly-auth-v1|"+nonce, a.Sig) {
		_ = write(frame{T: "error", Err: "auth"})
		return
	}
	start, _ := rand.Int(rand.Reader, big.NewInt(1<<40))
	c := &client{device: a.Device, next: start.Int64(), flight: map[int64]int64{}, out: make(chan frame, 32), kick: cancel, wake: make(chan struct{}, 1), acked: make(chan struct{}, 1)}
	s.hub.add(c)
	defer s.hub.remove(c)
	// Asked only now, so that a device removed meanwhile is either refused here
	// or found in the hub and disconnected.
	uid, err := s.store.DeviceOwner(a.Device)
	if err != nil {
		return
	}
	c.setUID(uid)
	if uid == "" {
		if !s.hub.sit(c) {
			_ = write(frame{T: "error", Err: "busy"})
			return
		}
		defer s.hub.stand(c)
	}
	if write(frame{T: "ready", UID: uid, Vapid: s.push.public}) != nil {
		return
	}
	go s.writer(ctx, cancel, c, ws, write)
	c.nudge()

	for {
		var wait time.Duration
		if c.uid == "" {
			// Long enough to scan a linking code, not to sit here for good.
			if wait = time.Until(born.Add(time.Hour)); wait <= 0 {
				return
			}
			ws.SetReadLimit(smallFrame)
		} else {
			s.hub.stand(c)
			ws.SetReadLimit(maxFrame)
		}
		f, err := read(wait)
		if err != nil {
			return
		}
		if f.T == "ack" {
			if seqs := c.landed(f.Seqs); len(seqs) > 0 && s.store.Ack(c.device, seqs) == nil {
				select {
				case c.acked <- struct{}{}:
				default:
				}
			}
			continue
		}
		reply := s.handle(c, ip, f)
		reply.ID = f.ID
		if reply.T == "" {
			reply.T = "ok"
			if reply.Err != "" {
				reply.T = "error"
			}
		}
		select {
		case c.out <- reply:
		case <-ctx.Done():
			return
		}
	}
}

// writer is the only goroutine that sends after the handshake. It streams the
// queue in order, one batch in flight at a time, until each batch is acked.
func (s *Server) writer(ctx context.Context, cancel context.CancelFunc, c *client, ws *websocket.Conn, write func(frame) error) {
	defer cancel()
	ping := time.NewTicker(45 * time.Second)
	defer ping.Stop()
	var last int64
	inflight := false
	deliver := func() error {
		if inflight {
			return nil
		}
		q, err := s.store.Pending(c.device, last, batchSize)
		if err != nil || len(q) == 0 {
			return err
		}
		last, inflight = q[len(q)-1].Seq, true
		c.number(q)
		return write(frame{T: "msgs", Msgs: q})
	}
	for {
		var err error
		select {
		case <-ctx.Done():
			return
		case f := <-c.out:
			err = write(f)
		case <-c.wake:
			err = deliver()
		case <-c.acked:
			inflight = false
			err = deliver()
		case <-ping.C:
			p, done := context.WithTimeout(ctx, 15*time.Second)
			err = ws.Ping(p)
			done()
		}
		if err != nil {
			return
		}
	}
}

func fail(e string) frame { return frame{Err: e} }

func (s *Server) handle(c *client, ip string, f frame) frame {
	if !s.limits.allow("req:"+c.device, 600, time.Minute) {
		return fail("rate")
	}
	if c.uid == "" {
		// Another device may have added this one since it connected.
		u, _ := s.store.DeviceOwner(c.device)
		c.setUID(u)
	}
	// Limits follow the account, because devices are free to make.
	who := c.uid
	if who == "" {
		who = ip
	}
	switch f.T {
	case "ping":
		return frame{T: "pong"}

	case "wait": // a new device asks to receive its linking message
		if c.uid != "" {
			return frame{}
		}
		if !s.limits.allow("wait:"+ip, 20, time.Hour) {
			return fail("rate")
		}
		if s.store.AddPending(c.device, time.Now()) != nil {
			return fail("internal")
		}
		return frame{}

	case "put_list":
		return s.putList(c, ip, f)

	case "get_user":
		if !s.limits.allow("lookup:"+who, 600, time.Minute) {
			return fail("rate")
		}
		l, sig, err := s.store.User(f.UID)
		if err != nil {
			return fail("not_found")
		}
		return frame{UID: f.UID, List: l, Sig: sig}

	case "put_keys":
		if len(f.OTKs) > maxOTKs {
			return fail("too_many")
		}
		if c.uid == "" && !s.store.Waiting(c.device) {
			return fail("not_linked")
		}
		if !s.limits.allowN("keys:"+who, len(f.OTKs)+1, 5000, time.Hour) {
			return fail("rate")
		}
		for _, k := range append(slices.Clone(f.OTKs), deref(f.Fallback)...) {
			if !verify(c.device, "tacitly-otk-v1|"+k.Key, k.Sig) || len(k.Key) > 64 {
				return fail("bad_key")
			}
		}
		n, err := s.store.PutKeys(c.device, f.OTKs, f.Fallback)
		if err != nil {
			return fail("internal")
		}
		return frame{Count: &n}

	case "claim":
		if c.uid == "" {
			return fail("not_linked")
		}
		if _, ok := validKey(f.Device); !ok {
			return fail("not_found")
		}
		// Keeps one account from draining another's one-time keys.
		if !s.limits.allow("claims:"+c.uid, 1000, time.Hour) || !s.limits.allow("claim:"+c.uid+f.Device, 10, time.Hour) {
			return fail("rate")
		}
		k, left, err := s.store.Claim(f.Device)
		if err != nil {
			return fail("not_found")
		}
		if o := s.hub.get(f.Device); o != nil && left < maxOTKs/4 {
			select {
			case o.out <- frame{T: "low_keys", Count: &left}:
			default:
			}
		}
		return frame{Key: &k}

	case "send":
		return s.send(c, f)

	case "live":
		return s.live(c, f)

	case "carry":
		return s.carry(c, f)

	case "fetch":
		return s.fetch(c, f)

	case "set_push":
		if f.Push != "" {
			if err := checkSubscription(f.Push); err != nil {
				return fail("bad_push")
			}
		}
		if s.store.SetPush(c.device, f.Push) != nil {
			return fail("internal")
		}
		return frame{}

	case "upload": // permission to upload one blob
		if c.uid == "" {
			return fail("not_linked")
		}
		if !s.limits.allow("upload:"+c.uid, 200, time.Hour) {
			return fail("rate")
		}
		return frame{Token: s.tokens.issue(c.uid)}

	case "ice":
		// Otherwise anyone could borrow our bandwidth without a join code.
		if c.uid == "" {
			return fail("not_linked")
		}
		if !s.limits.allow("ice:"+c.uid, 120, time.Hour) {
			return fail("rate")
		}
		return frame{Ice: s.iceServers(c.uid)}

	case "delete_account":
		if c.uid == "" || !verify(c.uid, "tacitly-delete-v1|"+c.uid, f.Sig) {
			return fail("auth")
		}
		ds, err := s.store.DeleteUser(c.uid)
		s.carrier.changed()
		if err != nil {
			return fail("internal")
		}
		for _, d := range ds {
			if o := s.hub.get(d); o != nil && o != c {
				o.kick()
			}
		}
		c.setUID("")
		return frame{}
	}
	return fail("unknown_request")
}

func deref(k *SignedKey) []SignedKey {
	if k == nil {
		return nil
	}
	return []SignedKey{*k}
}

func (s *Server) putList(c *client, ip string, f frame) frame {
	var l deviceList
	if len(f.List) > 8<<10 || json.Unmarshal([]byte(f.List), &l) != nil || l.V != 1 {
		return fail("bad_list")
	}
	if !verify(l.UID, "tacitly-list-v1|"+f.List, f.Sig) {
		return fail("bad_signature")
	}
	if len(l.Devices) == 0 || len(l.Devices) > maxDevices {
		return fail("too_many_devices")
	}
	var ids []string
	for _, d := range l.Devices {
		if _, ok := validKey(d.ID); !ok || slices.Contains(ids, d.ID) {
			return fail("bad_list")
		}
		ids = append(ids, d.ID)
	}
	// Any holder of the account key may publish (that is how recovery works),
	// but the publishing device has to be on the list it publishes.
	if !slices.Contains(ids, c.device) {
		return fail("bad_list")
	}
	if !s.limits.allow("list:"+l.UID, 60, time.Hour) {
		return fail("rate")
	}
	if _, _, err := s.store.User(l.UID); err != nil {
		if e := s.tryCode(ip, f.Code); e != "" {
			return fail(e)
		}
		if !s.limits.allow("register:"+ip, 20, time.Hour) {
			return fail("rate")
		}
	}
	removed, err := s.store.PutList(l.UID, f.List, f.Sig, l.Ver, ids)
	if errors.Is(err, errStale) {
		return fail("stale")
	}
	if errors.Is(err, errBanned) {
		return fail("removed")
	}
	if err != nil {
		return fail("bad_list")
	}
	c.setUID(l.UID)
	s.carrier.changed()
	for _, d := range removed {
		if o := s.hub.get(d); o != nil {
			o.kick()
		}
	}
	return frame{UID: l.UID}
}

func (s *Server) send(c *client, f frame) frame {
	if c.uid == "" {
		return fail("not_linked")
	}
	if len(f.To) == 0 || len(f.To) > maxFanout {
		return fail("too_many")
	}
	items := map[string][]string{}
	size := 0
	for _, e := range f.To {
		if len(e.Body) > maxEnvelope || e.Body == "" {
			return fail("too_large")
		}
		if len(e.Device) > 64 {
			return fail("bad_device")
		}
		items[e.Device] = append(items[e.Device], e.Body)
		size += len(e.Body)
	}
	if !s.limits.allowN("send:"+c.uid, len(f.To), 6000, time.Minute) || !s.limits.allowN("bytes:"+c.uid, size, 256<<20, time.Hour) {
		return fail("rate")
	}
	if s.lowDisk() {
		return fail("full")
	}
	// One person may not fill another's queue. Their own devices are their own business.
	stored, unknown, full, err := s.store.Enqueue(items, time.Now(), s.cfg.QueueQuota, func(owner, device string, n, bytes int) bool {
		return owner == c.uid || owner == "" ||
			s.limits.allowN("to:"+c.uid+device, n, 3000, time.Hour) && s.limits.allowN("tob:"+c.uid+device, bytes, 16<<20, time.Hour)
	})
	if err != nil {
		return fail("internal")
	}
	// Phones nearby may bring the same ones again.
	for _, e := range f.To {
		if stored[e.Device] {
			s.carrier.first(e.Body)
		}
	}
	for d := range stored {
		if o := s.hub.get(d); o != nil {
			o.nudge()
		} else if f.Wake != "" {
			call := f.Wake == "call" && s.limits.allow("ring:"+c.uid, 40, time.Minute)
			s.push.wake(d, call)
		}
	}
	return frame{Unknown: unknown, Full: full}
}

// live hands something of the moment, such as "is typing", to devices connected
// right now. Nothing is stored and nobody is woken. The answer is the same
// whether or not anyone was there, so it cannot be used to see who is online.
func (s *Server) live(c *client, f frame) frame {
	if c.uid == "" {
		return fail("not_linked")
	}
	if len(f.To) == 0 || len(f.To) > maxLiveTo {
		return fail("too_many")
	}
	for _, e := range f.To {
		if e.Body == "" || len(e.Body) > maxLive || len(e.Device) > 64 {
			return fail("too_large")
		}
	}
	if !s.limits.allowN("live:"+c.uid, len(f.To), 2400, time.Minute) {
		return fail("rate")
	}
	for _, e := range f.To {
		// Within reach of one sender, a device gets few of these: they share a
		// channel with things that matter more.
		if o := s.hub.get(e.Device); o != nil && o.linked.Load() && s.limits.allow("liveto:"+c.uid+e.Device, 40, time.Minute) {
			select {
			case o.out <- frame{T: "live", Body: e.Body}:
			default:
			}
		}
	}
	return frame{}
}

// iceServers mints short-lived TURN credentials (coturn's shared-secret scheme).
// The name differs per person and day, so coturn can limit each without knowing who.
func (s *Server) iceServers(uid string) []ice {
	var out []ice
	if len(s.cfg.StunURLs) > 0 {
		out = append(out, ice{URLs: s.cfg.StunURLs})
	}
	if s.cfg.TurnSecret != "" && len(s.cfg.TurnURLs) > 0 {
		now := time.Now()
		alias := hmac.New(sha256.New, []byte(s.cfg.TurnSecret))
		_, _ = fmt.Fprintf(alias, "tacitly-turn|%s|%d", uid, now.Unix()/86400)
		user := fmt.Sprintf("%d:%s", now.Add(6*time.Hour).Unix(), b64.EncodeToString(alias.Sum(nil)[:9]))
		m := hmac.New(sha1.New, []byte(s.cfg.TurnSecret))
		m.Write([]byte(user))
		out = append(out, ice{s.cfg.TurnURLs, user, base64.StdEncoding.EncodeToString(m.Sum(nil))})
	}
	return out
}

func (s *Server) janitor(ctx context.Context) {
	t := time.NewTicker(10 * time.Minute)
	defer t.Stop()
	for {
		if err := s.sweep(time.Now()); err != nil {
			log.Printf("sweep: %v", err)
		}
		// Accounts removed with -remove-user leave open connections behind.
		for _, c := range s.hub.all() {
			if u, err := s.store.DeviceOwner(c.device); err == nil && u == "" && c.linked.Load() {
				c.kick()
			}
		}
		s.limits.prune()
		s.tokens.prune()
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// flusher forces the write-ahead log to disk once a second. Doing it for every
// message makes delivery several times slower; this way a power cut can lose
// about a second, and a crash of the relay alone loses nothing.
func (s *Server) flusher(ctx context.Context) {
	t := time.NewTicker(time.Second)
	defer t.Stop()
	wal := filepath.Join(s.cfg.DataDir, "tacitly.db-wal")
	var last time.Time
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		st, err := os.Stat(wal)
		if err != nil || st.ModTime().Equal(last) {
			continue
		}
		if f, err := os.OpenFile(wal, os.O_RDWR, 0); err == nil {
			last = st.ModTime()
			_ = f.Sync()
			_ = f.Close()
		}
	}
}
