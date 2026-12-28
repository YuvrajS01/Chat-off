package main

import (
	"bytes"
	"crypto/hmac"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

type Server struct {
	cfg     Config
	store   *Store
	hub     *hub
	limits  *limiter
	carrier *carrier
	tokens  *tokens
	push    *pusher

	mu       sync.Mutex
	incoming int64 // bytes promised to uploads that are still arriving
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
	return &Server{cfg: cfg, store: st, hub: &hub{m: map[string]*client{}, conns: map[string]int{}, idle: map[*client]bool{}}, limits: &limiter{m: map[string]*window{}}, carrier: newCarrier(), tokens: &tokens{m: map[string]permit{}}, push: p}, nil
}

func (s *Server) Close() { s.store.db.Close() }

func (s *Server) Handler() http.Handler {
	m := http.NewServeMux()
	m.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) { _, _ = io.WriteString(w, "ok") })
	m.HandleFunc("GET /ws", s.serveWS)
	m.HandleFunc("GET /.well-known/assetlinks.json", s.assetLinks)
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

// Tells Android that invite links to this server may open in the Tacitly app.
// Only an app signed with the certificate named here gets them.
func (s *Server) assetLinks(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "max-age=3600")
	_ = json.NewEncoder(w).Encode([]any{map[string]any{
		"relation": []string{"delegate_permission/common.handle_all_urls"},
		"target": map[string]any{
			"namespace":                "android_app",
			"package_name":             "io.github.yuvrajs01.tacitly",
			"sha256_cert_fingerprints": s.cfg.AppCerts,
		},
	}})
}

// Lets the sign-up form say whether a join code is needed, and whether it is
// right, before any account exists. Wrong guesses share put_list's limit.
func (s *Server) checkJoin(w http.ResponseWriter, r *http.Request) {
	s.cors(w, r)
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(10 * time.Second))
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
	uid, ok := s.tokens.use(r.Header.Get("X-Token"))
	if !ok {
		http.Error(w, "token", http.StatusForbidden)
		return
	}
	if r.ContentLength > s.cfg.MaxBlob {
		http.Error(w, "too large", http.StatusRequestEntityTooLarge)
		return
	}
	// Room is set aside before the first byte, for the account and for everyone.
	size := r.ContentLength
	if size < 0 {
		size = s.cfg.MaxBlob
	}
	if !s.limits.allowN("blobs:"+uid, int(size), blobBudget, 24*time.Hour) || !s.reserve(size) {
		http.Error(w, "storage full", http.StatusInsufficientStorage)
		return
	}
	defer s.release(size)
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
	n, err := io.Copy(tmp, &patient{http.MaxBytesReader(w, r.Body, size), http.NewResponseController(w)})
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
		_ = s.store.DropBlob(id)
		http.Error(w, "internal", http.StatusInternalServerError)
		return
	}
	_, _ = io.WriteString(w, id)
}

// blobBudget is what one account may upload in a day.
const blobBudget = 2 << 30

func (s *Server) reserve(n int64) bool {
	used, err := s.store.BlobBytes()
	s.mu.Lock()
	defer s.mu.Unlock()
	if err != nil || used+s.incoming+n > s.cfg.BlobQuota || s.lowDisk() {
		return false
	}
	s.incoming += n
	return true
}

func (s *Server) release(n int64) {
	s.mu.Lock()
	s.incoming -= n
	s.mu.Unlock()
}

// lowDisk stops taking things in while there is still room to clean up.
func (s *Server) lowDisk() bool {
	var st syscall.Statfs_t
	return syscall.Statfs(s.cfg.DataDir, &st) == nil && int64(st.Bavail)*int64(st.Bsize) < s.cfg.MinFree
}

// patient gives up on an upload that has stopped arriving, however long it is.
type patient struct {
	r io.Reader
	c *http.ResponseController
}

func (p *patient) Read(b []byte) (int, error) {
	_ = p.c.SetReadDeadline(time.Now().Add(time.Minute))
	return p.r.Read(b)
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
	// Files first: removing them needs no room, so it works even on a full disk.
	ids, errs := s.store.Expired(now)
	for _, id := range ids {
		if err := os.Remove(s.blobPath(id)); err != nil && !errors.Is(err, os.ErrNotExist) {
			errs = errors.Join(errs, err)
			continue
		}
		errs = errors.Join(errs, s.store.DropBlob(id))
	}
	// Uploads abandoned by a crash, and files nothing refers to.
	if known, err := s.store.Blobs(); err == nil {
		files, _ := os.ReadDir(filepath.Join(s.cfg.DataDir, "blobs"))
		for _, f := range files {
			st, err := f.Info()
			if err != nil || known[f.Name()] || now.Sub(st.ModTime()) < 6*time.Hour {
				continue
			}
			errs = errors.Join(errs, os.Remove(s.blobPath(f.Name())))
		}
	}
	return errors.Join(errs, s.store.Expire(now, s.cfg.QueueTTL))
}

func (s *Server) clientIP(r *http.Request) string {
	if s.cfg.TrustProxy {
		// The last hop is the one our own proxy appended; earlier ones are forgeable.
		if x := r.Header.Values("X-Forwarded-For"); len(x) > 0 {
			p := strings.Split(x[len(x)-1], ",")
			return subnet(strings.TrimSpace(p[len(p)-1]))
		}
	}
	h, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return subnet(h)
}

// subnet treats the 2^64 addresses that one IPv6 line gets as one.
func subnet(ip string) string {
	a, err := netip.ParseAddr(ip)
	if err != nil {
		return ip
	}
	if a = a.Unmap(); a.Is4() {
		return a.String()
	}
	p, _ := a.WithZone("").Prefix(64)
	return p.String()
}

// widerNet is the /48 around an IPv6 subnet, which one customer can have all
// of. Empty for anything else.
func widerNet(sub string) string {
	p, err := netip.ParsePrefix(sub)
	if err != nil || !p.Addr().Is6() {
		return ""
	}
	w, _ := p.Addr().Prefix(48)
	return w.String()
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
		h.Set("Strict-Transport-Security", "max-age=31536000") // browsers ignore this on plain http
		h.Set("Permissions-Policy", "camera=(self), microphone=(self), display-capture=(self), geolocation=(self), payment=(), usb=(), serial=(), hid=(), midi=(), browsing-topics=()")
		h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; media-src 'self' blob: data:; font-src 'self' data:; connect-src 'self' blob: data:; worker-src 'self' blob:; frame-ancestors 'none'; base-uri 'self'; form-action 'none'")
		h.Set("Cache-Control", "no-cache")
		// Each build asks for its files under its own /v-…/ address, so browsers
		// can keep them for good and a new build never mixes with an old one.
		if rest, ok := strings.CutPrefix(r.URL.Path, "/v-"); ok {
			build, name, _ := strings.Cut(rest, "/")
			r.URL.Path = path.Clean("/" + name)
			if st, err := os.Stat(filepath.Join(dir, filepath.FromSlash(r.URL.Path))); err != nil || st.IsDir() {
				http.NotFound(w, r)
				return
			}
			// Only for the build that is really here, or a made-up address could pin these files.
			if page, err := os.ReadFile(filepath.Join(dir, "index.html")); err == nil && build != "" && bytes.Contains(page, []byte("/v-"+build+"/")) {
				h.Set("Cache-Control", "public, max-age=31536000, immutable")
			}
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

// tokens are single-use upload permits. Who asked is known only until the upload
// starts, to count it against their day, and is never stored with the file.
type tokens struct {
	mu sync.Mutex
	m  map[string]permit
}
type permit struct {
	uid string
	end time.Time
}

func (t *tokens) issue(uid string) string {
	k := randToken()
	t.mu.Lock()
	t.m[k] = permit{uid, time.Now().Add(10 * time.Minute)}
	t.mu.Unlock()
	return k
}

func (t *tokens) use(k string) (uid string, ok bool) {
	t.mu.Lock()
	defer t.mu.Unlock()
	p, ok := t.m[k]
	delete(t.m, k)
	return p.uid, ok && time.Now().Before(p.end)
}

func (t *tokens) prune() {
	t.mu.Lock()
	defer t.mu.Unlock()
	for k, p := range t.m {
		if time.Now().After(p.end) {
			delete(t.m, k)
		}
	}
}
