package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestWebAppServesCompressedCopies(t *testing.T) {
	dir := t.TempDir()
	for name, body := range map[string]string{"index.html": `home "/v-1/app.js"`, "app.js": "plain", "app.js.br": "small", "only.js": "plain"} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	h := webApp(dir)
	for _, p := range []string{"/v-1/gone.js", "/v-1/", "/v-1", "/v-1/../../etc/passwd"} {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, &http.Request{Method: http.MethodGet, URL: &url.URL{Path: p}, Header: http.Header{}})
		if w.Code != 404 || strings.Contains(w.Header().Get("Cache-Control"), "immutable") {
			t.Errorf("%s: %d %q", p, w.Code, w.Header().Get("Cache-Control"))
		}
	}
	for _, c := range []struct{ path, accept, body, enc string }{
		{"/app.js", "gzip, deflate, br, zstd", "small", "br"},
		{"/app.js", "gzip", "plain", ""},
		{"/app.js", "br;q=0", "plain", ""},
		{"/only.js", "br", "plain", ""},
		{"/", "br", `home "/v-1/app.js"`, ""},
		{"/i", "br", `home "/v-1/app.js"`, ""},
		{"/v-1/app.js", "br", "small", "br"},
		{"/v-2/only.js", "br", "plain", ""},
	} {
		r := httptest.NewRequest(http.MethodGet, c.path, nil)
		r.Header.Set("Accept-Encoding", c.accept)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		b, _ := io.ReadAll(w.Body)
		if w.Code != 200 || string(b) != c.body || w.Header().Get("Content-Encoding") != c.enc {
			t.Errorf("%s (%s): %d %q %q", c.path, c.accept, w.Code, b, w.Header().Get("Content-Encoding"))
		}
		if kept := strings.Contains(w.Header().Get("Cache-Control"), "immutable"); kept != strings.HasPrefix(c.path, "/v-1/") {
			t.Errorf("%s: cache %q", c.path, w.Header().Get("Cache-Control"))
		}
		if c.path == "/app.js" && (w.Header().Get("Content-Type") != "text/javascript; charset=utf-8" || w.Header().Get("Vary") == "") {
			t.Errorf("%s: headers %v", c.path, w.Header())
		}
	}
}
