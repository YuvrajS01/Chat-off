// Command tacitly-server is the Tacitly relay. It forwards sealed envelopes
// between devices and keeps them only until they are delivered or expire.
package main

import (
	"context"
	"errors"
	"flag"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"
)

type Config struct {
	Addr         string
	DataDir      string
	JoinCode     string // when set, new accounts must present it
	QueueTTL     time.Duration
	MaxBlob      int64
	BlobQuota    int64 // total bytes of blobs kept on disk
	TurnSecret   string
	TurnURLs     []string
	StunURLs     []string
	PushSubject  string
	TrustProxy   bool
	AllowOrigins []string
	WebDir       string
}

func env(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

func envInt(k string, def int64) int64 {
	if v := os.Getenv(k); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			log.Fatalf("%s: %v", k, err)
		}
		return n
	}
	return def
}

func list(s string) []string {
	var out []string
	for _, p := range strings.Split(s, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func main() {
	health := flag.Bool("health", false, "probe a running server and exit")
	flag.Parse()

	cfg := Config{
		Addr:         env("TACITLY_ADDR", ":8480"),
		DataDir:      env("TACITLY_DATA", "./data"),
		JoinCode:     env("TACITLY_JOIN_CODE", ""),
		QueueTTL:     time.Duration(envInt("TACITLY_QUEUE_DAYS", 14)) * 24 * time.Hour,
		MaxBlob:      envInt("TACITLY_MAX_BLOB_MB", 100) << 20,
		BlobQuota:    envInt("TACITLY_BLOB_QUOTA_MB", 10240) << 20,
		TurnSecret:   env("TACITLY_TURN_SECRET", ""),
		TurnURLs:     list(env("TACITLY_TURN_URLS", "")),
		StunURLs:     list(env("TACITLY_STUN_URLS", "")),
		PushSubject:  env("TACITLY_PUSH_SUBJECT", ""),
		TrustProxy:   env("TACITLY_TRUST_PROXY", "") == "1",
		AllowOrigins: list(env("TACITLY_ORIGINS", "")),
		WebDir:       env("TACITLY_WEB_DIR", ""),
	}

	if *health {
		addr := cfg.Addr
		if strings.HasPrefix(addr, ":") {
			addr = "127.0.0.1" + addr
		}
		c := http.Client{Timeout: 3 * time.Second}
		r, err := c.Get("http://" + addr + "/health")
		if err != nil || r.StatusCode != http.StatusOK {
			os.Exit(1)
		}
		return
	}

	s, err := NewServer(cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer s.Close()

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go s.janitor(ctx)

	hs := &http.Server{Addr: cfg.Addr, Handler: s.Handler(), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 2 * time.Minute}
	go func() {
		<-ctx.Done()
		c, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		s.hub.closeAll()
		_ = hs.Shutdown(c)
	}()
	// Deliberately the only routine log line: no addresses, users or messages.
	log.Printf("tacitly relay listening on %s", cfg.Addr)
	if err := hs.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
