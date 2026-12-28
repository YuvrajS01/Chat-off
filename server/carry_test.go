package main

import (
	"encoding/binary"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func todaysHint(d dev) string {
	h := hintOf(d.id, time.Now().Unix()/86400)
	return b64.EncodeToString(h[:])
}

func ticket(d dev, by dev, in time.Duration) string {
	name, until := todaysHint(d), time.Now().Add(in).Unix()/60
	sig, _ := b64.DecodeString(by.sign(fmt.Sprintf("tacitly-fetch-v1|%s|%d", name, until)))
	raw, _ := b64.DecodeString(name)
	return b64.EncodeToString(append(binary.BigEndian.AppendUint32(raw, uint32(until)), sig...))
}

func member(t *testing.T, h *httptest.Server) (*conn, dev) {
	t.Helper()
	user, d := newKey(), newKey()
	c := dial(t, h, d)
	if r := c.publish(user, 1, "", d); r.Err != "" {
		t.Fatal(r.Err)
	}
	return c, d
}

func TestCarriedMessagesArriveOnce(t *testing.T) {
	_, h := start(t, nil)
	a, _ := member(t, h)
	c, _ := member(t, h)
	b, bd := member(t, h)
	to := []envelope{{todaysHint(bd), "sealed"}, {todaysHint(newKey()), "for a stranger"}, {"junk", "x"}}
	for _, who := range []*conn{a, c, a} {
		if r := who.req(frame{T: "carry", To: to}); r.Err != "" || r.Unknown != nil {
			t.Fatalf("must say the same whoever it is for: %+v", r)
		}
	}
	q := b.msgs()
	if len(q) != 1 || q[0].Body != "sealed" {
		t.Fatalf("got %+v", q)
	}
	b.write(frame{T: "ack", Seqs: []int64{q[0].Seq}})
	// Sent directly first, then brought by a neighbour.
	if r := a.req(frame{T: "send", To: []envelope{{bd.id, "both ways"}}}); r.Err != "" {
		t.Fatal(r.Err)
	}
	c.req(frame{T: "carry", To: []envelope{{todaysHint(bd), "both ways"}}})
	if q := b.msgs(); len(q) != 1 || q[0].Body != "both ways" {
		t.Fatalf("got %+v", q)
	}
	if f, err := b.tryRead(200 * time.Millisecond); err == nil {
		t.Fatalf("came twice: %+v", f)
	}
}

func TestCarryLimits(t *testing.T) {
	_, h := start(t, nil)
	a, _ := member(t, h)
	_, bd := member(t, h)
	if r := a.req(frame{T: "carry", To: []envelope{{todaysHint(bd), strings.Repeat("x", maxCarryBody+1)}}}); r.Err != "too_large" {
		t.Fatal(r.Err)
	}
	if r := dial(t, h, newKey()).req(frame{T: "carry", To: []envelope{{todaysHint(bd), "x"}}}); r.Err != "not_linked" {
		t.Fatal(r.Err)
	}
	many := make([]envelope, maxCarry)
	for i := range many {
		many[i] = envelope{todaysHint(bd), fmt.Sprint(i)}
	}
	for i := range 7 {
		if r := a.req(frame{T: "carry", To: many}); (r.Err == "rate") != (i == 6) {
			t.Fatalf("round %d: %q", i, r.Err)
		}
	}
}

func TestFetchNeedsAFreshTicketFromTheDeviceItself(t *testing.T) {
	_, h := start(t, nil)
	a, _ := member(t, h)
	c, cd := member(t, h)
	b, bd := member(t, h)
	b.ws.CloseNow()
	time.Sleep(50 * time.Millisecond)
	a.req(frame{T: "send", To: []envelope{{bd.id, "one"}, {bd.id, strings.Repeat("x", maxCarryBody+1)}, {bd.id, "two"}}})
	for what, bad := range map[string]string{
		"signed by someone else": ticket(bd, cd, 10*time.Minute),
		"out of date":            ticket(bd, bd, -2*time.Minute),
		"good for too long":      ticket(bd, bd, time.Hour),
		"junk":                   "abc",
	} {
		if r := c.req(frame{T: "fetch", Tickets: []string{bad}}); r.Err != "" || len(r.To) != 0 {
			t.Fatalf("%s: %+v", what, r)
		}
	}
	good := ticket(bd, bd, 10*time.Minute)
	r := c.req(frame{T: "fetch", Tickets: []string{good}})
	if len(r.To) != 2 || r.To[0] != (envelope{todaysHint(bd), "one"}) || r.To[1].Body != "two" {
		t.Fatalf("got %+v", r)
	}
	if r := c.req(frame{T: "fetch", Tickets: []string{good}}); len(r.To) != 0 {
		t.Fatalf("handed out again: %+v", r)
	}
	// Another phone still gets them, and so does the device once it is online.
	if r := a.req(frame{T: "fetch", Tickets: []string{good}}); len(r.To) != 2 {
		t.Fatalf("got %+v", r)
	}
	b = dial(t, h, bd)
	if q := b.msgs(); len(q) != 3 {
		t.Fatalf("collecting must not delete: %d", len(q))
	}
	if r := c.req(frame{T: "fetch", Tickets: []string{ticket(bd, bd, 5*time.Minute)}}); len(r.To) != 0 {
		t.Fatal("a device that is online gets its own")
	}
}
