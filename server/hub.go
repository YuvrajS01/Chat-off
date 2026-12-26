package main

import (
	"context"
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"slices"
	"sync"
	"time"

	"github.com/coder/websocket"
)

const (
	maxFrame    = 1 << 20
	maxDevices  = 6
	maxFanout   = 400 // 50 people, each with a few devices
	maxEnvelope = 96 << 10
	batchSize   = 100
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
	Seqs    []int64    `json:"seqs,omitempty"`
	Unknown []string   `json:"unknown,omitempty"`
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
}

type hub struct {
	mu sync.RWMutex
	m  map[string]*client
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
	ws, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		OriginPatterns:  s.cfg.AllowOrigins,
		CompressionMode: websocket.CompressionDisabled, // payloads are ciphertext
	})
	if err != nil {
		return
	}
	defer ws.CloseNow()
	ws.SetReadLimit(maxFrame)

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
		c := ctx
		if d > 0 {
			var done context.CancelFunc
			c, done = context.WithTimeout(ctx, d)
			defer done()
		}
		_, b, err := ws.Read(c)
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
	uid, err := s.store.DeviceOwner(a.Device)
	if err != nil {
		return
	}

	c := &client{device: a.Device, uid: uid, out: make(chan frame, 32), kick: cancel, wake: make(chan struct{}, 1), acked: make(chan struct{}, 1)}
	s.hub.add(c)
	defer s.hub.remove(c)
	if write(frame{T: "ready", UID: uid, Vapid: s.push.public}) != nil {
		return
	}
	go s.writer(ctx, cancel, c, ws, write)
	c.nudge()

	for {
		f, err := read(0)
		if err != nil {
			return
		}
		if f.T == "ack" {
			if len(f.Seqs) > 0 && len(f.Seqs) <= 1000 && s.store.Ack(c.device, f.Seqs) == nil {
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
		c.uid, _ = s.store.DeviceOwner(c.device)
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
		if !s.limits.allow("lookup:"+c.device, 300, time.Minute) {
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
		// Keeps one account from draining another's one-time keys.
		if !s.limits.allow("claim:"+c.device+f.Device, 10, time.Hour) {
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
		if !s.limits.allow("upload:"+c.device, 200, time.Hour) {
			return fail("rate")
		}
		return frame{Token: s.tokens.issue()}

	case "ice":
		// Otherwise anyone could borrow our bandwidth without a join code.
		if c.uid == "" {
			return fail("not_linked")
		}
		return frame{Ice: s.iceServers()}

	case "delete_account":
		if c.uid == "" || !verify(c.uid, "tacitly-delete-v1|"+c.uid, f.Sig) {
			return fail("auth")
		}
		ds, err := s.store.DeleteUser(c.uid)
		if err != nil {
			return fail("internal")
		}
		for _, d := range ds {
			if o := s.hub.get(d); o != nil && o != c {
				o.kick()
			}
		}
		c.uid = ""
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
	if _, _, err := s.store.User(l.UID); err != nil {
		if s.cfg.JoinCode != "" && !hmac.Equal([]byte(f.Code), []byte(s.cfg.JoinCode)) {
			if !s.limits.allow("code:"+ip, 10, time.Hour) {
				return fail("rate")
			}
			return fail("join_code")
		}
		if !s.limits.allow("register:"+ip, 20, time.Hour) {
			return fail("rate")
		}
	}
	removed, err := s.store.PutList(l.UID, f.List, f.Sig, l.Ver, ids)
	if errors.Is(err, errStale) {
		return fail("stale")
	}
	if err != nil {
		return fail("bad_list")
	}
	c.uid = l.UID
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
	for _, e := range f.To {
		if len(e.Body) > maxEnvelope || e.Body == "" {
			return fail("too_large")
		}
		items[e.Device] = append(items[e.Device], e.Body)
	}
	if !s.limits.allowN("send:"+c.device, len(f.To), 6000, time.Minute) {
		return fail("rate")
	}
	stored, unknown, err := s.store.Enqueue(items, time.Now())
	if errors.Is(err, errFull) {
		return fail("full")
	}
	if err != nil {
		return fail("internal")
	}
	for d := range stored {
		if o := s.hub.get(d); o != nil {
			o.nudge()
		} else if f.Wake != "" {
			s.push.wake(d, f.Wake == "call")
		}
	}
	return frame{Unknown: unknown}
}

// iceServers mints short-lived TURN credentials (coturn's shared-secret scheme).
func (s *Server) iceServers() []ice {
	var out []ice
	if len(s.cfg.StunURLs) > 0 {
		out = append(out, ice{URLs: s.cfg.StunURLs})
	}
	if s.cfg.TurnSecret != "" && len(s.cfg.TurnURLs) > 0 {
		user := fmt.Sprintf("%d:t", time.Now().Add(12*time.Hour).Unix())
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
		s.limits.prune()
		s.tokens.prune()
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}
