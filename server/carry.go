package main

import (
	"crypto/sha256"
	"encoding/binary"
	"fmt"
	"sync"
	"time"
)

// Phones without internet hand their messages to phones nearby. One that is
// online passes them on here (carry), and collects what waits for the others
// (fetch). It learns nothing it did not hear over the radio already: bodies are
// sealed, and a device is named only by a hint that changes daily.

const (
	maxCarry     = 50
	maxCarryBody = (12<<10 - 14) * 4 / 3 // what fits in a packet between phones
	maxTickets   = 20
	maxFetch     = 20 // messages for one device at a time
	ticketLen    = 8 + 4 + 64
	ticketAge    = 15 // minutes
	givenFor     = 6 * time.Hour
)

type hint [8]byte

func hintOf(device string, day int64) (h hint) {
	s := sha256.Sum256(fmt.Appendf(nil, "tacitly-mesh-v1|%s|%d", device, day))
	copy(h[:], s[:])
	return
}

func parseHint(s string) (h hint, ok bool) {
	b, err := b64.DecodeString(s)
	if err != nil || len(b) != len(h) {
		return h, false
	}
	copy(h[:], b)
	return h, true
}

// carrier is what the relay remembers to pass messages between phones. Only in
// memory: none of it is worth keeping.
type carrier struct {
	mu    sync.Mutex
	day   int64
	stale bool
	hints map[hint]string

	// Messages seen lately, so that ten phones bringing the same one count once.
	recent, older map[[16]byte]struct{}
	given         map[string]given // by who collected and for which device
}

type given struct {
	seq int64
	at  time.Time
}

func newCarrier() *carrier {
	return &carrier{stale: true, recent: map[[16]byte]struct{}{}, given: map[string]given{}}
}

// changed says that devices came or went.
func (c *carrier) changed() {
	c.mu.Lock()
	c.stale = true
	c.mu.Unlock()
}

// first reports whether a body is new here, and remembers it.
func (c *carrier) first(body string) bool {
	if len(body) > maxCarryBody {
		return true
	}
	s := sha256.Sum256([]byte(body))
	k := [16]byte(s[:16])
	c.mu.Lock()
	defer c.mu.Unlock()
	if _, ok := c.recent[k]; ok {
		return false
	}
	if _, ok := c.older[k]; ok {
		return false
	}
	if len(c.recent) >= 50000 {
		c.older, c.recent = c.recent, map[[16]byte]struct{}{}
	}
	c.recent[k] = struct{}{}
	return true
}

// device finds whose hint this is. Clocks differ, so a day either way counts.
func (c *carrier) device(s *Store, h hint, now time.Time) (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if day := now.Unix() / 86400; c.stale || day != c.day {
		ids, err := s.ids(`SELECT device FROM devices`)
		if err != nil {
			return "", err
		}
		c.hints = make(map[hint]string, 3*len(ids))
		for _, d := range ids {
			for i := day - 1; i <= day+1; i++ {
				c.hints[hintOf(d, i)] = d
			}
		}
		c.day, c.stale = day, false
	}
	return c.hints[h], nil
}

func (c *carrier) since(key string, now time.Time) int64 {
	c.mu.Lock()
	defer c.mu.Unlock()
	if g := c.given[key]; now.Sub(g.at) < givenFor {
		return g.seq
	}
	return 0
}

func (c *carrier) gave(key string, seq int64, now time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.given) > 20000 {
		for k, g := range c.given {
			if now.Sub(g.at) >= givenFor {
				delete(c.given, k)
			}
		}
		if len(c.given) > 20000 {
			clear(c.given) // Sent twice does no harm.
		}
	}
	c.given[key] = given{seq, now}
}

// carry takes messages that a phone heard nearby. The answer is the same whether
// or not they were for anyone here, so it cannot be used to find out who is.
func (s *Server) carry(c *client, f frame) frame {
	if c.uid == "" {
		return fail("not_linked")
	}
	if len(f.To) == 0 || len(f.To) > maxCarry {
		return fail("too_many")
	}
	size := 0
	for _, e := range f.To {
		if e.Body == "" || len(e.Body) > maxCarryBody {
			return fail("too_large")
		}
		size += len(e.Body)
	}
	if !s.limits.allowN("carry:"+c.uid, len(f.To), 300, time.Minute) || !s.limits.allowN("carryb:"+c.uid, size, 32<<20, time.Hour) {
		return fail("rate")
	}
	if s.lowDisk() {
		return fail("full")
	}
	now := time.Now()
	items := map[string][]string{}
	for _, e := range f.To {
		h, ok := parseHint(e.Device)
		if !ok {
			continue
		}
		d, err := s.carrier.device(s.store, h, now)
		if err != nil {
			return fail("internal")
		}
		if d != "" && s.carrier.first(e.Body) {
			items[d] = append(items[d], e.Body)
		}
	}
	if len(items) == 0 {
		return frame{}
	}
	// The same limits as for sending. Passing on must not be a way around them.
	stored, _, _, err := s.store.Enqueue(items, now, s.cfg.QueueQuota, func(_, device string, n, bytes int) bool {
		return s.limits.allowN("to:"+c.uid+device, n, 3000, time.Hour) && s.limits.allowN("tob:"+c.uid+device, bytes, 16<<20, time.Hour)
	})
	if err != nil {
		return fail("internal")
	}
	for d := range stored {
		if o := s.hub.get(d); o != nil {
			o.nudge()
		} else if s.limits.allow("carrywake:"+d, 12, time.Hour) {
			// Nobody can say what is inside, so it may be no more than a receipt.
			s.push.wake(d, false)
		}
	}
	return frame{}
}

// fetch hands over what waits for devices nearby that signed a ticket for it.
// Nothing is deleted: only the device itself can say that it arrived.
func (s *Server) fetch(c *client, f frame) frame {
	if c.uid == "" {
		return fail("not_linked")
	}
	if len(f.Tickets) == 0 || len(f.Tickets) > maxTickets {
		return fail("too_many")
	}
	if !s.limits.allow("fetch:"+c.uid, 20, time.Minute) {
		return fail("rate")
	}
	now := time.Now()
	var out []envelope
	size := 0
	for _, t := range f.Tickets {
		b, err := b64.DecodeString(t)
		if err != nil || len(b) != ticketLen {
			continue
		}
		until := int64(binary.BigEndian.Uint32(b[8:]))
		if m := now.Unix() / 60; until <= m || until > m+ticketAge {
			continue
		}
		name := b64.EncodeToString(b[:8])
		d, err := s.carrier.device(s.store, hint(b[:8]), now)
		if err != nil {
			return fail("internal")
		}
		if d == "" || !verify(d, fmt.Sprintf("tacitly-fetch-v1|%s|%d", name, until), b64.EncodeToString(b[12:])) || s.hub.get(d) != nil {
			continue
		}
		// Counted for each phone that collects. One that heard a ticket and
		// keeps what it gets must not leave the others with nothing.
		key := c.uid + d
		q, err := s.store.Small(d, s.carrier.since(key, now), maxCarryBody, maxFetch)
		if err != nil {
			return fail("internal")
		}
		for _, m := range q {
			if size += len(m.Body); size > maxBatchBytes || !s.limits.allowN("fetchb:"+c.uid, len(m.Body), 32<<20, time.Hour) {
				return frame{To: out}
			}
			out = append(out, envelope{name, m.Body})
			s.carrier.gave(key, m.Seq, now)
		}
	}
	return frame{To: out}
}
