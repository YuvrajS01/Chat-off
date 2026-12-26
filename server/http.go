package main

import (
	"crypto/hmac"
	"errors"
	"io"
	"mime"
	"net"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

type Server struct {
	cfg    Config
	store  *Store
	hub    *hub
	limits *limiter
	tokens *tokens
	push   *pusher
}

func NewServer(cfg Config) (*Server, error) {
	st, err := OpenStore(cfg.DataDir)
	if err != nil {
		return nil, err
	}
	p, err := newPusher(st, cfg.PushSubject)
	if err != nil {
		st.db.Close()
		return nil, err
	}
	return &Server{cfg: cfg, store: st, hub: &hub{m: map[string]*client{}}, limits: &limiter{m: map[string]*window{}}, tokens: &tokens{m: map[string]time.Time{}}, push: p}, nil
}

func (s *Server) Close() { s.store.db.Close() }

func (s *Server) Handler() http.Handler {
	m := http.NewServeMux()
	m.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) { _, _ = io.WriteString(w, "ok") })
	m.HandleFunc("GET /ws", s.serveWS)
	m.HandleFunc("POST /join", s.checkJoin)
	m.HandleFunc("PUT /blob", s.putBlob)
	m.HandleFunc("GET /blob/{id}", s.getBlob)
	m.HandleFunc("OPTIONS /blob", func(w http.ResponseWriter, r *http.Request) { s.cors(w, r) })
	m.HandleFunc("OPTIONS /blob/{id}", func(w http.ResponseWriter, r *http.Request) { s.cors(w, r) })
	if s.cfg.WebDir != "" {
		m.Handle("GET /", webApp(s.cfg.WebDir))
	}
	return m
}

// Lets the sign-up form say whether a join code is needed, and whether it is
// right, before any account exists. Wrong guesses share put_list's limit.
func (s *Server) checkJoin(w http.ResponseWriter, r *http.Request) {
	s.cors(w, r)
	code, _ := io.ReadAll(io.LimitReader(r.Body, 256))
	switch s.tryCode(s.clientIP(r), string(code)) {
	case "":
		w.WriteHeader(http.StatusNoContent)
	case "rate":
		http.Error(w, "rate", http.StatusTooManyRequests)
	default:
		http.Error(w, "join_code", http.StatusForbidden)
	}
}

// Ten wrong guesses an hour. After that even the right code is refused, or the
// limit would not stop anyone from finding it.
func (s *Server) tryCode(ip, code string) string {
	if s.cfg.JoinCode == "" {
		return ""
	}
	if code == "" { // Only asking whether one is needed.
		return "join_code"
	}
	k := "code:" + ip
	if s.limits.spent(k, 10) {
		return "rate"
	}
	if hmac.Equal([]byte(code), []byte(s.cfg.JoinCode)) {
		return ""
	}
	s.limits.allow(k, 10, time.Hour)
	return "join_code"
}

func (s *Server) cors(w http.ResponseWriter, r *http.Request) {
	o := r.Header.Get("Origin")
	if o == "" {
		return
	}
	host := strings.TrimPrefix(strings.TrimPrefix(o, "https://"), "http://")
	for _, p := range s.cfg.AllowOrigins {
		if ok, _ := filepath.Match(p, host); ok {
			h := w.Header()
			h.Set("Access-Control-Allow-Origin", o)
			h.Set("Vary", "Origin")
			h.Set("Access-Control-Allow-Headers", "X-Token, X-Ttl, Content-Type")
			h.Set("Access-Control-Allow-Methods", "GET, PUT")
			return
		}
	}
}

var blobID = regexp.MustCompile(`^[A-Za-z0-9_-]{32}$`)

func (s *Server) blobPath(id string) string { return filepath.Join(s.cfg.DataDir, "blobs", id) }

func (s *Server) putBlob(w http.ResponseWriter, r *http.Request) {
	s.cors(w, r)
	if !s.tokens.use(r.Header.Get("X-Token")) {
		http.Error(w, "token", http.StatusForbidden)
		return
	}
	if r.ContentLength > s.cfg.MaxBlob {
		http.Error(w, "too large", http.StatusRequestEntityTooLarge)
		return
	}
	ttl := s.cfg.QueueTTL
	if v, err := strconv.Atoi(r.Header.Get("X-Ttl")); err == nil && v > 0 {
		ttl = min(ttl, time.Duration(v)*time.Second)
	}
	tmp, err := os.CreateTemp(filepath.Join(s.cfg.DataDir, "blobs"), "up-*")
	if err != nil {
		http.Error(w, "internal", http.StatusInternalServerError)
		return
	}
	defer os.Remove(tmp.Name())
	n, err := io.Copy(tmp, http.MaxBytesReader(w, r.Body, s.cfg.MaxBlob))
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		code := http.StatusBadRequest
		var mb *http.MaxBytesError
		if errors.As(err, &mb) {
			code = http.StatusRequestEntityTooLarge
		}
		http.Error(w, "upload failed", code)
		return
	}
	id := randToken()
	if err := s.store.AddBlob(id, n, time.Now().Add(ttl), s.cfg.BlobQuota); err != nil {
		http.Error(w, "storage full", http.StatusInsufficientStorage)
		return
	}
	if err := os.Rename(tmp.Name(), s.blobPath(id)); err != nil {
		http.Error(w, "internal", http.StatusInternalServerError)
		return
	}
	_, _ = io.WriteString(w, id)
}

func (s *Server) getBlob(w http.ResponseWriter, r *http.Request) {
	s.cors(w, r)
	id := r.PathValue("id")
	if !blobID.MatchString(id) || !s.limits.allow("get:"+s.clientIP(r), 600, time.Minute) {
		http.NotFound(w, r)
		return
	}
	if live, err := s.store.BlobLive(id, time.Now()); err != nil || !live {
		http.NotFound(w, r)
		return
	}
	f, err := os.Open(s.blobPath(id))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer f.Close()
	h := w.Header()
	h.Set("Content-Type", "application/octet-stream")
	h.Set("Cache-Control", "no-store")
	h.Set("X-Content-Type-Options", "nosniff")
	http.ServeContent(w, r, "", time.Time{}, f)
}

func (s *Server) sweep(now time.Time) error {
	ids, err := s.store.Expire(now, s.cfg.QueueTTL)
	if err != nil {
		return err
	}
	for _, id := range ids {
		if err := os.Remove(s.blobPath(id)); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	// Uploads abandoned by a crash.
	old, _ := filepath.Glob(filepath.Join(s.cfg.DataDir, "blobs", "up-*"))
	for _, p := range old {
		if st, err := os.Stat(p); err == nil && now.Sub(st.ModTime()) > 6*time.Hour {
			_ = os.Remove(p)
		}
	}
	return nil
}

func (s *Server) clientIP(r *http.Request) string {
	if s.cfg.TrustProxy {
		// The last hop is the one our own proxy appended; earlier ones are forgeable.
		if x := r.Header.Values("X-Forwarded-For"); len(x) > 0 {
			p := strings.Split(x[len(x)-1], ",")
			return strings.TrimSpace(p[len(p)-1])
		}
	}
	h, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return h
}

// webApp serves the Flutter build with the isolation headers SQLite needs in
// the browser and a policy that limits what an injected script could reach.
func webApp(dir string) http.Handler {
	fs := http.FileServer(http.Dir(dir))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Cross-Origin-Opener-Policy", "same-origin")
		h.Set("Cross-Origin-Embedder-Policy", "require-corp")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; media-src 'self' blob: data:; font-src 'self' data:; connect-src 'self' blob: data:; worker-src 'self' blob:; frame-ancestors 'none'; base-uri 'self'; form-action 'none'")
		h.Set("Cache-Control", "no-cache")
		// Each build asks for its files under its own /v-…/ address, so browsers
		// can keep them for good and a new build never mixes with an old one.
		if rest, ok := strings.CutPrefix(r.URL.Path, "/v-"); ok {
			_, name, _ := strings.Cut(rest, "/")
			r.URL.Path = path.Clean("/" + name)
			if st, err := os.Stat(filepath.Join(dir, filepath.FromSlash(r.URL.Path))); err != nil || st.IsDir() {
				http.NotFound(w, r)
				return
			}
			h.Set("Cache-Control", "public, max-age=31536000, immutable")
		}
		if p := filepath.Join(dir, filepath.Clean("/"+r.URL.Path)); r.URL.Path != "/" {
			if _, err := os.Stat(p); err != nil && filepath.Ext(p) == "" {
				r.URL.Path = "/" // client-side route such as /i
			}
		}
		if serveBrotli(w, r, dir) {
			return
		}
		fs.ServeHTTP(w, r)
	})
}

// serveBrotli sends the copy that tool/build_web.sh compressed ahead of time,
// which is smaller than anything a proxy can make while someone waits.
func serveBrotli(w http.ResponseWriter, r *http.Request, dir string) bool {
	name := path.Clean("/" + r.URL.Path)
	kind := mime.TypeByExtension(path.Ext(name))
	if path.Ext(name) == ".ttf" {
		kind = "font/ttf"
	}
	if kind == "" {
		return false
	}
	f, err := os.Open(filepath.Join(dir, filepath.FromSlash(name)+".br"))
	if err != nil {
		return false
	}
	defer func() { _ = f.Close() }()
	st, err := f.Stat()
	if err != nil || st.IsDir() {
		return false
	}
	w.Header().Set("Vary", "Accept-Encoding")
	if !acceptsBrotli(r.Header.Get("Accept-Encoding")) {
		return false
	}
	w.Header().Set("Content-Type", kind)
	w.Header().Set("Content-Encoding", "br")
	http.ServeContent(w, r, name, st.ModTime(), f)
	return true
}

func acceptsBrotli(accept string) bool {
	for _, e := range strings.Split(accept, ",") {
		name, q, _ := strings.Cut(e, ";")
		if strings.TrimSpace(name) == "br" {
			return strings.TrimSpace(q) != "q=0"
		}
	}
	return false
}

// limiter is a fixed-window counter kept only in memory.
type limiter struct {
	mu sync.Mutex
	m  map[string]*window
}
type window struct {
	n   int
	end time.Time
}

func (l *limiter) allow(k string, max int, per time.Duration) bool { return l.allowN(k, 1, max, per) }

// spent reports whether a limit is used up, without counting this as a try.
func (l *limiter) spent(k string, max int) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	w := l.m[k]
	return w != nil && time.Now().Before(w.end) && w.n >= max
}

func (l *limiter) allowN(k string, n, max int, per time.Duration) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	w := l.m[k]
	if w == nil || now.After(w.end) {
		w = &window{end: now.Add(per)}
		l.m[k] = w
	}
	if w.n+n > max {
		return false
	}
	w.n += n
	return true
}

func (l *limiter) prune() {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	for k, w := range l.m {
		if now.After(w.end) {
			delete(l.m, k)
		}
	}
}

// tokens are single-use upload permits, so blobs are not tied to a device.
type tokens struct {
	mu sync.Mutex
	m  map[string]time.Time
}

func (t *tokens) issue() string {
	k := randToken()
	t.mu.Lock()
	t.m[k] = time.Now().Add(10 * time.Minute)
	t.mu.Unlock()
	return k
}

func (t *tokens) use(k string) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	e, ok := t.m[k]
	delete(t.m, k)
	return ok && time.Now().Before(e)
}

func (t *tokens) prune() {
	t.mu.Lock()
	defer t.mu.Unlock()
	for k, e := range t.m {
		if time.Now().After(e) {
			delete(t.m, k)
		}
	}
}
