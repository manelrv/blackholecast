package main

import (
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"
)

func status(h http.Handler, path string) int {
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
	return rec.Code
}

func TestSearchDisabledWithoutBothCredentials(t *testing.T) {
	cases := map[string]map[string]string{
		"none":        {},
		"key only":    {"PODCASTINDEX_API_KEY": "fake-key"},
		"secret only": {"PODCASTINDEX_API_SECRET": "fake-secret"},
	}
	for name, env := range cases {
		t.Run(name, func(t *testing.T) {
			h := newHandler(func(k string) string { return env[k] })
			if got := status(h, "/v1/search/podcasts?q=x"); got != http.StatusServiceUnavailable {
				t.Errorf("search status = %d, want 503", got)
			}
			if got := status(h, "/health"); got != http.StatusOK {
				t.Errorf("health status = %d, want 200", got)
			}
		})
	}
}

// run() builds its options with baseOptions: /health names the full commit the
// binary was linked with (main.commit, set by the Dockerfile from
// SOURCE_COMMIT), which the deploy workflow reads; main.version (the short
// display version) is not what it reports.
func TestHealthNamesTheLinkedCommit(t *testing.T) {
	oldCommit, oldVersion := commit, version
	t.Cleanup(func() { commit, version = oldCommit, oldVersion })
	h := func() *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		api := newHandler(func(string) string { return "" }, baseOptions(nil, nil, nil)...)
		api.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/health", nil))
		return rec
	}
	commit, version = "0123456789abcdef0123456789abcdef01234567", "0123456"
	want := "{\"status\":\"ok\",\"commit\":\"" + commit + "\"}\n"
	if rec := h(); rec.Code != http.StatusOK || rec.Body.String() != want {
		t.Errorf("health = %d %q, want 200 %q", rec.Code, rec.Body.String(), want)
	}
	commit = ""
	if rec := h(); rec.Code != http.StatusOK || rec.Body.String() != "{\"status\":\"ok\"}\n" {
		t.Errorf("no commit linked: health = %d %q, want the body without commit", rec.Code, rec.Body.String())
	}
}

func TestSearchEnabledWithBothCredentials(t *testing.T) {
	env := map[string]string{"PODCASTINDEX_API_KEY": "fake-key", "PODCASTINDEX_API_SECRET": "fake-secret"}
	h := newHandler(func(k string) string { return env[k] })
	// Invalid query is rejected with 400 (not 503), proving search is wired; no network is used.
	if got := status(h, "/v1/search/podcasts?q="); got != http.StatusBadRequest {
		t.Errorf("status = %d, want 400", got)
	}
}

func TestAppTokenFromEnv(t *testing.T) {
	env := map[string]string{"BLACKHOLECAST_APP_TOKEN": "fake-token"}
	h := newHandler(func(k string) string { return env[k] })
	if got := status(h, "/v1/search/podcasts?q=x"); got != http.StatusUnauthorized {
		t.Errorf("without header = %d, want 401", got)
	}
	req := httptest.NewRequest(http.MethodGet, "/v1/search/podcasts?q=x", nil)
	req.Header.Set("X-App-Token", "fake-token")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusServiceUnavailable { // search not configured, but past the token check
		t.Errorf("with header = %d, want 503", rec.Code)
	}
	if got := status(h, "/health"); got != http.StatusOK {
		t.Errorf("health = %d, want 200", got)
	}
	// Unset: open.
	open := newHandler(func(string) string { return "" })
	if got := status(open, "/v1/search/podcasts?q=x"); got != http.StatusServiceUnavailable {
		t.Errorf("unset token = %d, want 503 (allowed through)", got)
	}
}

func TestAppTokenListFromEnv(t *testing.T) {
	env := map[string]string{"BLACKHOLECAST_APP_TOKEN": " new-token , old-token ,"}
	h := newHandler(func(k string) string { return env[k] })
	for tok, want := range map[string]int{"new-token": 503, "old-token": 503, "third": 401, "": 401} {
		req := httptest.NewRequest(http.MethodGet, "/v1/search/podcasts?q=x", nil)
		if tok != "" {
			req.Header.Set("X-App-Token", tok)
		}
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != want { // 503: search not configured, but past the token check
			t.Errorf("token %q = %d, want %d", tok, rec.Code, want)
		}
	}
	// A value with no entry is the same as unset.
	env["BLACKHOLECAST_APP_TOKEN"] = " , "
	open := newHandler(func(k string) string { return env[k] })
	if got := status(open, "/v1/search/podcasts?q=x"); got != http.StatusServiceUnavailable {
		t.Errorf("empty list = %d, want 503 (allowed through)", got)
	}
}

func TestTrustCFConnectingIPFromEnv(t *testing.T) {
	get := func(env map[string]string) int {
		h := newHandler(func(k string) string { return env[k] })
		n := 0
		for i := 0; i < 160; i++ {
			req := httptest.NewRequest(http.MethodGet, "/v1/search/podcasts?q=", nil)
			req.RemoteAddr = "10.0.0.1:1"
			req.Header.Set("CF-Connecting-IP", "203.0.113."+strconv.Itoa(i+1))
			rec := httptest.NewRecorder()
			h.ServeHTTP(rec, req)
			if rec.Code == http.StatusTooManyRequests {
				n++
			}
		}
		return n
	}
	if n := get(map[string]string{"BLACKHOLECAST_TRUST_CF_CONNECTING_IP": "true"}); n != 0 {
		t.Errorf("trusted: %d throttled, want 0 (each header IP has its own budget)", n)
	}
	for _, v := range []string{"", "false", "1", "TRUE"} {
		if n := get(map[string]string{"BLACKHOLECAST_TRUST_CF_CONNECTING_IP": v}); n != 40 {
			t.Errorf("value %q: %d throttled, want 40 (shared peer budget of 120)", v, n)
		}
	}
}

func TestRunHealthcheck(t *testing.T) {
	ok := httptest.NewServer(newHandler(func(string) string { return "" }))
	defer ok.Close()
	addr := strings.TrimPrefix(ok.URL, "http://")
	_, port, _ := net.SplitHostPort(addr)
	if got := runHealthcheck(":"+port, ok.Client()); got != 0 {
		t.Errorf("healthy = %d, want 0", got)
	}

	bad := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer bad.Close()
	_, badPort, _ := net.SplitHostPort(strings.TrimPrefix(bad.URL, "http://"))
	if got := runHealthcheck("0.0.0.0:"+badPort, bad.Client()); got != 1 {
		t.Errorf("500 = %d, want 1", got)
	}

	l, _ := net.Listen("tcp", "127.0.0.1:0")
	_, closedPort, _ := net.SplitHostPort(l.Addr().String())
	l.Close()
	if got := runHealthcheck(":"+closedPort, &http.Client{Timeout: time.Second}); got != 1 {
		t.Errorf("nothing listening = %d, want 1", got)
	}
	if got := runHealthcheck("not-an-addr", &http.Client{Timeout: time.Second}); got != 1 {
		t.Errorf("bad addr = %d, want 1", got)
	}
}

func TestHealthcheckHonorsBindHostAndRedirects(t *testing.T) {
	// Explicit non-loopback-wildcard host is probed, not 127.0.0.1.
	ln, err := net.Listen("tcp", "127.0.0.2:0")
	if err != nil {
		t.Skipf("127.0.0.2 unavailable: %v", err)
	}
	s := &http.Server{Handler: newHandler(func(string) string { return "" })}
	go s.Serve(ln)
	defer s.Close()
	c := &http.Client{Timeout: time.Second}
	if got := runHealthcheck(ln.Addr().String(), c); got != 0 {
		t.Errorf("explicit host 127.0.0.2: exit = %d, want 0", got)
	}
	_, port, _ := net.SplitHostPort(ln.Addr().String())
	for _, addr := range []string{"0.0.0.0:" + port, ":" + port} {
		if got := runHealthcheck(addr, c); got != 1 { // nothing on 127.0.0.1:port
			t.Errorf("wildcard %q probes 127.0.0.1: exit = %d, want 1", addr, got)
		}
	}

	// Wildcards map to loopback.
	l4, _ := net.Listen("tcp", "127.0.0.1:0")
	s4 := &http.Server{Handler: newHandler(func(string) string { return "" })}
	go s4.Serve(l4)
	defer s4.Close()
	_, p4, _ := net.SplitHostPort(l4.Addr().String())
	for _, addr := range []string{"0.0.0.0:" + p4, ":" + p4, "127.0.0.1:" + p4} {
		if got := runHealthcheck(addr, c); got != 0 {
			t.Errorf("%q: exit = %d, want 0", addr, got)
		}
	}
	// IPv6 wildcard also tries [::1].
	if l6, err := net.Listen("tcp6", "[::1]:0"); err == nil {
		s6 := &http.Server{Handler: newHandler(func(string) string { return "" })}
		go s6.Serve(l6)
		defer s6.Close()
		_, p6, _ := net.SplitHostPort(l6.Addr().String())
		if got := runHealthcheck("[::]:"+p6, c); got != 0 {
			t.Errorf("[::] wildcard with listener on [::1]: exit = %d, want 0", got)
		}
	}

	// Redirects are not followed: only a direct 200 counts.
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(200) }))
	defer target.Close()
	redir := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL+"/health", http.StatusFound)
	}))
	defer redir.Close()
	_, rp, _ := net.SplitHostPort(strings.TrimPrefix(redir.URL, "http://"))
	if got := runHealthcheck("127.0.0.1:"+rp, c); got != 1 {
		t.Errorf("redirect to a 200: exit = %d, want 1", got)
	}
}

func TestSubmissionWarnsWithoutBothReadWriteKeysAndNeverLogsValues(t *testing.T) {
	for name, env := range map[string]map[string]string{
		"none":        {},
		"key only":    {"PODCASTINDEX_RW_KEY": "rw-key-value"},
		"secret only": {"PODCASTINDEX_RW_SECRET": "rw-secret-value"},
	} {
		t.Run(name, func(t *testing.T) {
			logs := captureLogs(t)
			newHandler(func(k string) string { return env[k] })
			if !strings.Contains(logs.String(), "submission disabled") || !strings.Contains(logs.String(), "PODCASTINDEX_RW_KEY") {
				t.Errorf("no warning: %q", logs)
			}
			if strings.Contains(logs.String(), "rw-key-value") || strings.Contains(logs.String(), "rw-secret-value") {
				t.Error("warning leaks a value")
			}
		})
	}
}

func TestSubmissionEnabledWithBothReadWriteKeys(t *testing.T) {
	logs := captureLogs(t)
	env := map[string]string{"PODCASTINDEX_RW_KEY": "rw-key-value", "PODCASTINDEX_RW_SECRET": "rw-secret-value"}
	newHandler(func(k string) string { return env[k] })
	if strings.Contains(logs.String(), "submission disabled") {
		t.Errorf("warned although both keys are set: %q", logs)
	}
	if strings.Contains(logs.String(), "rw-key-value") || strings.Contains(logs.String(), "rw-secret-value") {
		t.Error("log leaks a value")
	}
}
