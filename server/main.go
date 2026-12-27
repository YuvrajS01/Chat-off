// Command tacitly-server is the Tacitly relay. It forwards sealed envelopes
// between devices and keeps them only until they are delivered or expire.
package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"flag"
	"fmt"
	"io"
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
	QueueQuota   int64 // total bytes of waiting messages
	MinFree      int64 // refuse new data when the disk has less than this left
	TurnSecret   string
	TurnURLs     []string
	StunURLs     []string
	PushSubject  string
	TrustProxy   bool
	AllowOrigins []string
	WebDir       string
	AppCerts     []string // which signatures of the Android app may open invite links
}

// The certificate of the app on the project's releases page.
const officialCert = "C9:FF:28:69:8C:1E:0B:17:33:56:BB:4A:81:5E:FC:FF:E7:4A:2F:C0:FC:DD:F0:3F:83:82:CF:26:17:00:18:B8"

// certs reads fingerprints as apksigner prints them, or with colons, and gives
// them the only way Android understands: AA:BB:CC.
func certs(s string) []string {
	out := list(s)
	for i, c := range out {
		b, err := hex.DecodeString(strings.ReplaceAll(c, ":", ""))
		if err != nil || len(b) != sha256.Size {
			log.Fatalf("TACITLY_APP_CERT: %q is not a SHA-256 fingerprint", c)
		}
		out[i] = strings.ReplaceAll(fmt.Sprintf("% X", b), " ", ":")
	}
	return out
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
	remove := flag.String("remove-user", "", "delete an account by its user id and keep it out")
	restore := flag.String("allow-user", "", "let a removed user id sign up again")
	flag.Parse()

	cfg := Config{
		Addr:         env("TACITLY_ADDR", ":8480"),
		DataDir:      env("TACITLY_DATA", "./data"),
		JoinCode:     env("TACITLY_JOIN_CODE", ""),
		QueueTTL:     time.Duration(envInt("TACITLY_QUEUE_DAYS", 14)) * 24 * time.Hour,
		MaxBlob:      envInt("TACITLY_MAX_BLOB_MB", 100) << 20,
		BlobQuota:    envInt("TACITLY_BLOB_QUOTA_MB", 10240) << 20,
		QueueQuota:   envInt("TACITLY_QUEUE_QUOTA_MB", 2048) << 20,
		MinFree:      envInt("TACITLY_MIN_FREE_MB", 256) << 20,
		TurnSecret:   env("TACITLY_TURN_SECRET", ""),
		TurnURLs:     list(env("TACITLY_TURN_URLS", "")),
		StunURLs:     list(env("TACITLY_STUN_URLS", "")),
		PushSubject:  env("TACITLY_PUSH_SUBJECT", ""),
		TrustProxy:   env("TACITLY_TRUST_PROXY", "") == "1",
		AllowOrigins: list(env("TACITLY_ORIGINS", "")),
		WebDir:       env("TACITLY_WEB_DIR", ""),
		AppCerts:     certs(env("TACITLY_APP_CERT", officialCert)),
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

	if *remove != "" || *restore != "" {
		if err := manage(cfg.DataDir, *remove, *restore); err != nil {
			log.Fatal(err)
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
	go s.flusher(ctx)

	hs := &http.Server{Addr: cfg.Addr, Handler: s.Handler(), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 2 * time.Minute, MaxHeaderBytes: 32 << 10,
		ErrorLog: log.New(io.Discard, "", 0)} // its messages contain visitors' addresses
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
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
	<-stopped // let uploads that were nearly done finish
}

// manage runs beside a live relay, which disconnects a removed user within ten minutes.
func manage(dir, remove, restore string) error {
	st, err := OpenStore(dir)
	if err != nil {
		return err
	}
	defer st.db.Close()
	for _, uid := range []string{remove, restore} {
		if _, ok := validKey(uid); uid != "" && !ok {
			return errors.New("that is not a user id")
		}
	}
	if remove != "" {
		return st.Ban(remove)
	}
	return st.Unban(restore)
}
