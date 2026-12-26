package main

import (
	"strings"
	"testing"
	"time"
)

func TestLiveIsNeverStored(t *testing.T) {
	s, h := start(t, nil)
	a, b, off := newKey(), newKey(), newKey()
	ca, cb := dial(t, h, a), dial(t, h, b)
	ok(t, ca.publish(newKey(), 1, "", a))
	ok(t, cb.publish(newKey(), 1, "", b, off))

	here := ca.req(frame{T: "live", To: []envelope{{b.id, "typing"}}})
	away := ca.req(frame{T: "live", To: []envelope{{off.id, "typing"}}})
	nobody := ca.req(frame{T: "live", To: []envelope{{newKey().id, "typing"}}})
	here.ID, away.ID, nobody.ID = 0, 0, 0
	if ok(t, here).T != ok(t, away).T || here.T != ok(t, nobody).T || len(away.Unknown)+len(nobody.Unknown) > 0 {
		t.Fatalf("the answer tells who is online: %+v %+v %+v", here, away, nobody)
	}
	if f := cb.read(); f.T != "live" || f.Body != "typing" {
		t.Fatalf("not delivered: %+v", f)
	}
	for _, d := range []dev{b, off} {
		if q, err := s.store.Pending(d.id, 0, 10); err != nil || len(q) != 0 {
			t.Fatalf("stored: %v %v", q, err)
		}
	}
}

func TestLiveLimits(t *testing.T) {
	_, h := start(t, nil)
	a, b := newKey(), newKey()
	ca, cb := dial(t, h, a), dial(t, h, b)
	if r := ca.req(frame{T: "live", To: []envelope{{b.id, "x"}}}); r.Err != "not_linked" {
		t.Fatalf("a device without an account may send: %+v", r)
	}
	ok(t, ca.publish(newKey(), 1, "", a))
	ok(t, cb.publish(newKey(), 1, "", b))
	if r := ca.req(frame{T: "live", To: []envelope{{b.id, strings.Repeat("x", maxLive+1)}}}); r.Err != "too_large" {
		t.Fatalf("large: %+v", r)
	}
	if r := ca.req(frame{T: "live", To: make([]envelope, maxLiveTo+1)}); r.Err != "too_many" {
		t.Fatalf("many: %+v", r)
	}
	for range 100 {
		ok(t, ca.req(frame{T: "live", To: []envelope{{b.id, "x"}}}))
	}
	n := 0
	for {
		if _, err := cb.tryRead(300 * time.Millisecond); err != nil {
			break
		}
		n++
	}
	if n == 0 || n > 40 {
		t.Fatalf("%d got through", n)
	}
}
