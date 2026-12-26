package main

import (
	"fmt"
	"os"
	"runtime"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"
)

// Fifty connected people, each sending to everyone: delivery has to stay fast
// and memory small. Timings depend on the machine, so this runs only on request:
// TACITLY_LOAD=1 go test -run FiftyPeople -v .
func TestFiftyPeople(t *testing.T) {
	if os.Getenv("TACITLY_LOAD") == "" {
		t.Skip("set TACITLY_LOAD=1 to run")
	}
	s, h := start(t, nil)
	go s.flusher(t.Context())
	const people, rounds = 50, 20
	cs, ids := make([]*conn, people), make([]string, people)
	for i := range cs {
		s.limits.mu.Lock()
		clear(s.limits.m) // everyone here shares one address
		s.limits.mu.Unlock()
		d := newKey()
		cs[i], ids[i] = dial(t, h, d), d.id
		ok(t, cs[i].publish(newKey(), 1, "", d))
	}
	var mu sync.Mutex
	var took []time.Duration
	var wg sync.WaitGroup
	for i, c := range cs {
		wg.Go(func() {
			for got := 0; got < rounds-1; {
				f, err := c.tryRead(20 * time.Second)
				if err != nil {
					t.Errorf("person %d: %v", i, err)
					return
				}
				var seqs []int64
				for _, m := range f.Msgs {
					var at int64
					fmt.Sscan(m.Body[:19], &at)
					mu.Lock()
					took = append(took, time.Since(time.Unix(0, at)))
					mu.Unlock()
					seqs = append(seqs, m.Seq)
					got++
				}
				if len(seqs) > 0 {
					c.write(frame{T: "ack", Seqs: seqs})
				}
			}
		})
	}
	pad := strings.Repeat("x", 1100)
	// One group message every 50 ms, each fanned out to 49 devices.
	for r := range rounds {
		var to []envelope
		body := fmt.Sprintf("%019d%s", time.Now().UnixNano(), pad)
		for i, id := range ids {
			if i != r {
				to = append(to, envelope{id, body})
			}
		}
		cs[r].n++
		cs[r].write(frame{T: "send", ID: cs[r].n, To: to})
		time.Sleep(50 * time.Millisecond)
	}
	wg.Wait()
	sort.Slice(took, func(i, j int) bool { return took[i] < took[j] })
	runtime.GC()
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	p50, p99 := took[len(took)/2], took[len(took)*99/100]
	t.Logf("%d deliveries, median %v, 99th percentile %v, heap %d MB", len(took), p50, p99, m.HeapInuse>>20)
	if p99 > 200*time.Millisecond {
		t.Errorf("99th percentile %v is over 200ms", p99)
	}
}
