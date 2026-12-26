package main

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"sync"
	"syscall"
	"time"

	webpush "github.com/SherClockHolmes/webpush-go"
)

// pusher sends contentless Web Push wake-ups. The same path serves UnifiedPush
// distributors, Google's push service and browsers.
type pusher struct {
	store           *Store
	public, private string
	subject         string
	http            *http.Client
	mu              sync.Mutex
	last            map[string]time.Time
	busy            map[string]bool
	slots           chan struct{}
}

func newPusher(st *Store, subject string) (*pusher, error) {
	pub, err := st.Meta("vapid_public")
	if err != nil {
		return nil, err
	}
	priv, err := st.Meta("vapid_private")
	if err != nil {
		return nil, err
	}
	if pub == "" || priv == "" {
		if priv, pub, err = webpush.GenerateVAPIDKeys(); err != nil {
			return nil, err
		}
		if err := errors.Join(st.SetMeta("vapid_public", pub), st.SetMeta("vapid_private", priv)); err != nil {
			return nil, err
		}
	}
	return &pusher{store: st, public: pub, private: priv, subject: subject, http: safeClient(), last: map[string]time.Time{}, busy: map[string]bool{}, slots: make(chan struct{}, 64)}, nil
}

func checkSubscription(raw string) error {
	if len(raw) > 2048 {
		return errors.New("too long")
	}
	var sub webpush.Subscription
	if err := json.Unmarshal([]byte(raw), &sub); err != nil {
		return err
	}
	u, err := url.Parse(sub.Endpoint)
	if err != nil {
		return err
	}
	if u.Scheme != "https" || u.Host == "" || u.User != nil {
		return errors.New("endpoint must be https")
	}
	if sub.Keys.Auth == "" || sub.Keys.P256dh == "" {
		return errors.New("missing keys")
	}
	return nil
}

func publicAddr(a netip.Addr) bool {
	a = a.Unmap()
	return a.IsGlobalUnicast() && !a.IsPrivate() && !netip.MustParsePrefix("100.64.0.0/10").Contains(a)
}

// safeClient refuses to connect to private addresses. Endpoints come from
// clients, so without this the relay could be used to probe its own network.
func safeClient() *http.Client {
	d := &net.Dialer{Timeout: 5 * time.Second, Control: func(_, addr string, _ syscall.RawConn) error {
		ap, err := netip.ParseAddrPort(addr)
		if err != nil {
			return err
		}
		if !publicAddr(ap.Addr()) {
			return errors.New("address not allowed")
		}
		return nil
	}}
	return &http.Client{
		Timeout:       6 * time.Second,
		Transport:     &http.Transport{DialContext: d.DialContext, MaxIdleConnsPerHost: 2, MaxResponseHeaderBytes: 16 << 10, IdleConnTimeout: time.Minute},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

func (p *pusher) wake(device string, call bool) {
	p.mu.Lock()
	now := time.Now()
	// One ping drains the whole queue, so bursts are collapsed. Calls keep their
	// own count, or a message just before one would silence it.
	key, gap := device, 5*time.Second
	if call {
		key, gap = "call:"+device, 3*time.Second
	}
	// A push service that never answers holds up only the device that chose it.
	if p.busy[key] || now.Sub(p.last[key]) < gap {
		p.mu.Unlock()
		return
	}
	select {
	case p.slots <- struct{}{}:
	default:
		p.mu.Unlock()
		return
	}
	p.last[key], p.busy[key] = now, true
	if len(p.last) > 5000 {
		for k, t := range p.last {
			if now.Sub(t) > time.Minute {
				delete(p.last, k)
			}
		}
	}
	p.mu.Unlock()

	go func() {
		defer func() {
			p.mu.Lock()
			delete(p.busy, key)
			p.mu.Unlock()
			<-p.slots
		}()
		raw, err := p.store.Push(device)
		if err != nil || raw == "" {
			return
		}
		var sub webpush.Subscription
		if json.Unmarshal([]byte(raw), &sub) != nil {
			return
		}
		ttl, urgency := 86400, webpush.UrgencyHigh
		if call {
			ttl = 45
		}
		ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
		defer cancel()
		r, err := webpush.SendNotificationWithContext(ctx, []byte("1"), &sub, &webpush.Options{
			HTTPClient: p.http, Subscriber: p.subject, TTL: ttl, Urgency: urgency,
			VAPIDPublicKey: p.public, VAPIDPrivateKey: p.private,
		})
		if err != nil {
			return
		}
		r.Body.Close()
		if r.StatusCode == http.StatusGone || r.StatusCode == http.StatusNotFound {
			_ = p.store.SetPush(device, "")
		}
	}()
}
