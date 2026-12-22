package httpapi_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/podcastindex"
)

const secret = "test-secret-value-never-real"

type fakeSearcher struct {
	calls   atomic.Int32
	lastQ   atomic.Value
	lastLim atomic.Int32
	results []podcastindex.Podcast
	err     error
}

func (f *fakeSearcher) SearchByTerm(_ context.Context, q string, limit int) ([]podcastindex.Podcast, error) {
	f.calls.Add(1)
	f.lastQ.Store(q)
	f.lastLim.Store(int32(limit))
	return f.results, f.err
}

func ptr[T any](v T) *T { return &v }

func do(h http.Handler, target, remote string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, target, nil)
	if remote != "" {
		req.RemoteAddr = remote
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func errorCode(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	if ct := rec.Header().Get("Content-Type"); ct != "application/json" {
		t.Errorf("Content-Type = %q", ct)
	}
	var body struct {
		Error struct{ Code, Message string }
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("not JSON: %q", rec.Body.String())
	}
	if body.Error.Code == "" || body.Error.Message == "" {
		t.Fatalf("missing code/message: %q", rec.Body.String())
	}
	return body.Error.Code
}

func TestSearchReturnsMappedResults(t *testing.T) {
	f := &fakeSearcher{results: []podcastindex.Podcast{
		{FeedURL: "https://a/feed", Title: "A", Author: ptr("Au"), EpisodeCount: ptr(3)},
	}}
	rec := do(httpapi.NewHandler(httpapi.WithSearcher(f)), "/v1/search/podcasts?q=+batman+", "")

	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	want := `{"results":[{"feedUrl":"https://a/feed","title":"A","author":"Au","imageUrl":null,"description":null,"episodeCount":3,"language":null}]}`
	if got := strings.TrimSpace(rec.Body.String()); got != want {
		t.Fatalf("body = %s\nwant   %s", got, want)
	}
	if q := f.lastQ.Load(); q != "batman" {
		t.Errorf("upstream q = %v, want trimmed", q)
	}
	if f.lastLim.Load() != 20 {
		t.Errorf("default limit = %d, want 20", f.lastLim.Load())
	}
}

func TestSearchEmptyResultIsEmptyArray(t *testing.T) {
	rec := do(httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{})), "/v1/search/podcasts?q=x", "")
	if got := strings.TrimSpace(rec.Body.String()); got != `{"results":[]}` {
		t.Fatalf("body = %s", got)
	}
}

func TestSearchValidation(t *testing.T) {
	cases := map[string]string{
		"missing q":   "/v1/search/podcasts",
		"empty q":     "/v1/search/podcasts?q=",
		"blank q":     "/v1/search/podcasts?q=+++",
		"201 chars":   "/v1/search/podcasts?q=" + strings.Repeat("a", 201),
		"limit zero":  "/v1/search/podcasts?q=x&limit=0",
		"limit 51":    "/v1/search/podcasts?q=x&limit=51",
		"limit neg":   "/v1/search/podcasts?q=x&limit=-1",
		"limit text":  "/v1/search/podcasts?q=x&limit=abc",
		"limit empty": "/v1/search/podcasts?q=x&limit=",
		"201 runes ñ": "/v1/search/podcasts?q=" + strings.Repeat("%C3%B1", 201),
	}
	for name, target := range cases {
		t.Run(name, func(t *testing.T) {
			f := &fakeSearcher{}
			rec := do(httpapi.NewHandler(httpapi.WithSearcher(f)), target, "")
			if rec.Code != 400 {
				t.Fatalf("status = %d, want 400", rec.Code)
			}
			if c := errorCode(t, rec); c != "invalid_request" {
				t.Errorf("code = %q", c)
			}
			if f.calls.Load() != 0 {
				t.Error("upstream called for invalid request")
			}
		})
	}
}

func TestSearchAcceptsBoundaries(t *testing.T) {
	for _, target := range []string{
		"/v1/search/podcasts?q=" + strings.Repeat("a", 200) + "&limit=1",
		"/v1/search/podcasts?q=" + strings.Repeat("%C3%B1", 200) + "&limit=50",
		"/v1/search/podcasts?q=x",
	} {
		rec := do(httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{})), target, "")
		if rec.Code != 200 {
			t.Errorf("%.60s: status = %d", target, rec.Code)
		}
	}
}

func TestSearchUnavailableWithoutCredentialsAndHealthStillServes(t *testing.T) {
	h := httpapi.NewHandler()
	rec := do(h, "/v1/search/podcasts?q=x", "")
	if rec.Code != 503 {
		t.Fatalf("status = %d", rec.Code)
	}
	if c := errorCode(t, rec); c != "search_unavailable" {
		t.Errorf("code = %q", c)
	}
	if do(h, "/health", "").Code != 200 {
		t.Error("/health must still serve")
	}
}

func TestSearchUpstreamFailureIs502(t *testing.T) {
	f := &fakeSearcher{err: errors.New("podcastindex: boom")}
	rec := do(httpapi.NewHandler(httpapi.WithSearcher(f)), "/v1/search/podcasts?q=x", "")
	if rec.Code != 502 {
		t.Fatalf("status = %d", rec.Code)
	}
	if c := errorCode(t, rec); c != "search_upstream_failed" {
		t.Errorf("code = %q", c)
	}
}

func TestSearchRejectsOtherMethods(t *testing.T) {
	req := httptest.NewRequest(http.MethodPost, "/v1/search/podcasts?q=x", nil)
	rec := httptest.NewRecorder()
	httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{})).ServeHTTP(rec, req)
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("status = %d", rec.Code)
	}
}

func TestSearchCache(t *testing.T) {
	now := time.Unix(1_000_000, 0)
	f := &fakeSearcher{results: []podcastindex.Podcast{{FeedURL: "https://a/feed", Title: "A"}}}
	h := httpapi.NewHandler(httpapi.WithSearcher(f), httpapi.WithClock(func() time.Time { return now }))

	first := do(h, "/v1/search/podcasts?q=Batman++Univ&limit=5", "")
	second := do(h, "/v1/search/podcasts?q=batman+univ&limit=5", "")
	if f.calls.Load() != 1 {
		t.Fatalf("upstream calls = %d, want 1 (normalized hit)", f.calls.Load())
	}
	if first.Body.String() != second.Body.String() {
		t.Error("cached body differs")
	}

	do(h, "/v1/search/podcasts?q=batman+univ&limit=6", "")
	if f.calls.Load() != 2 {
		t.Errorf("different limit must miss, calls = %d", f.calls.Load())
	}

	now = now.Add(5*time.Minute - time.Second)
	do(h, "/v1/search/podcasts?q=batman+univ&limit=5", "")
	if f.calls.Load() != 2 {
		t.Errorf("still fresh at 4:59, calls = %d", f.calls.Load())
	}
	now = now.Add(2 * time.Second)
	do(h, "/v1/search/podcasts?q=batman+univ&limit=5", "")
	if f.calls.Load() != 3 {
		t.Errorf("expired after 5 min, calls = %d", f.calls.Load())
	}
}

func TestSearchErrorsAreNotCached(t *testing.T) {
	f := &fakeSearcher{err: errors.New("x")}
	h := httpapi.NewHandler(httpapi.WithSearcher(f))
	do(h, "/v1/search/podcasts?q=x", "")
	do(h, "/v1/search/podcasts?q=x", "")
	if f.calls.Load() != 2 {
		t.Fatalf("calls = %d, want 2", f.calls.Load())
	}
}

func TestSearchCacheIsBounded(t *testing.T) {
	f := &fakeSearcher{}
	h := httpapi.NewHandler(httpapi.WithSearcher(f), httpapi.WithCacheSize(2),
		httpapi.WithRateLimit(1000, time.Minute))
	for _, q := range []string{"a", "b", "c"} {
		do(h, "/v1/search/podcasts?q="+q, "")
	}
	if f.calls.Load() != 3 {
		t.Fatalf("calls = %d", f.calls.Load())
	}
	do(h, "/v1/search/podcasts?q=a", "") // oldest was evicted
	if f.calls.Load() != 4 {
		t.Fatalf("evicted entry should miss, calls = %d", f.calls.Load())
	}
	do(h, "/v1/search/podcasts?q=c", "") // newest still cached
	if f.calls.Load() != 4 {
		t.Fatalf("recent entry should hit, calls = %d", f.calls.Load())
	}
}

func TestSearchRateLimitPerIP(t *testing.T) {
	now := time.Unix(1_000_000, 0)
	f := &fakeSearcher{}
	h := httpapi.NewHandler(httpapi.WithSearcher(f), httpapi.WithClock(func() time.Time { return now }))

	for i := 0; i < 120; i++ {
		if rec := do(h, "/v1/search/podcasts?q=x", "192.0.2.1:1111"); rec.Code != 200 {
			t.Fatalf("request %d: status = %d", i+1, rec.Code)
		}
	}
	rec := do(h, "/v1/search/podcasts?q=x", "192.0.2.1:2222") // same IP, other port
	if rec.Code != 429 {
		t.Fatalf("121st status = %d, want 429", rec.Code)
	}
	if c := errorCode(t, rec); c != "rate_limited" {
		t.Errorf("code = %q", c)
	}
	if rec.Header().Get("Retry-After") == "" {
		t.Error("missing Retry-After")
	}
	if rec := do(h, "/v1/search/podcasts?q=x", "192.0.2.2:1111"); rec.Code != 200 {
		t.Errorf("other IP status = %d, want 200", rec.Code)
	}
	if do(h, "/health", "192.0.2.1:1").Code != 200 {
		t.Error("/health must not be rate limited")
	}
	now = now.Add(time.Minute + time.Second)
	if rec := do(h, "/v1/search/podcasts?q=x", "192.0.2.1:3333"); rec.Code != 200 {
		t.Errorf("after window status = %d, want 200", rec.Code)
	}
}

// End to end with the real podcastindex client against a failing fake upstream:
// neither the secret nor the query may show in responses or logs.
func TestSecretAndQueryNeverLeak(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("q") == "okquery" {
			_, _ = w.Write([]byte(`{"status":"true","feeds":[{"url":"https://a/feed","title":"A"}]}`))
			return
		}
		http.Error(w, "upstream says "+secret+" "+r.Header.Get("Authorization"), 500)
	}))
	defer upstream.Close()

	var logs bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logs, &slog.HandlerOptions{Level: slog.LevelDebug}))
	client := podcastindex.New("TESTKEY123", secret, podcastindex.WithBaseURL(upstream.URL))
	h := httpapi.NewHandler(httpapi.WithSearcher(client), httpapi.WithLogger(logger))

	var bodies strings.Builder
	for _, target := range []string{
		"/v1/search/podcasts?q=privatequery",
		"/v1/search/podcasts?q=okquery",
		"/v1/search/podcasts?q=" + strings.Repeat("privatequery", 30),
	} {
		rec := do(h, target, "")
		bodies.WriteString(rec.Body.String())
		for k, v := range rec.Header() {
			bodies.WriteString(k + strings.Join(v, ","))
		}
	}
	for _, out := range []string{bodies.String(), logs.String()} {
		for _, bad := range []string{secret, "privatequery", "okquery"} {
			if strings.Contains(out, bad) {
				t.Errorf("output leaks %q: %s", bad, out)
			}
		}
	}
	if logs.Len() == 0 {
		t.Error("expected the upstream failure to be logged (without query/secret)")
	}
}

// leakCase drives the real podcastindex client against a fake upstream and
// checks that neither responses nor logs carry the key, secret or query.
func TestUpstreamFailuresNeverLeakKeySecretOrQuery(t *testing.T) {
	const apiKey = "LEAKKEY987"
	const query = "zebraquery"
	cases := map[string]struct {
		handler http.HandlerFunc
		opts    []podcastindex.Option
	}{
		"redirect": {handler: func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Location", "http://example.invalid:bad/"+r.URL.Query().Get("q")+"/"+r.Header.Get("X-Auth-Key"))
			w.WriteHeader(http.StatusFound)
		}},
		"redirect to other host": {handler: func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Location", "http://127.0.0.1:1/"+r.URL.Query().Get("q")+"/"+r.Header.Get("X-Auth-Key"))
			w.WriteHeader(http.StatusFound)
		}},
		"bad status": {handler: func(w http.ResponseWriter, r *http.Request) {
			http.Error(w, secret+apiKey+r.URL.Query().Get("q"), http.StatusInternalServerError)
		}},
		"bad json": {handler: func(w http.ResponseWriter, r *http.Request) {
			_, _ = w.Write([]byte("{" + secret + apiKey + r.URL.Query().Get("q")))
		}},
		"timeout": {
			handler: func(w http.ResponseWriter, r *http.Request) { time.Sleep(300 * time.Millisecond) },
			opts:    []podcastindex.Option{podcastindex.WithTimeout(30 * time.Millisecond)},
		},
		"network error": {handler: func(w http.ResponseWriter, r *http.Request) {
			hj := w.(http.Hijacker)
			conn, _, _ := hj.Hijack()
			_ = conn.Close()
		}},
	}
	for name, tc := range cases {
		t.Run(name, func(t *testing.T) {
			upstream := httptest.NewServer(tc.handler)
			defer upstream.Close()
			var logs bytes.Buffer
			logger := slog.New(slog.NewTextHandler(&logs, &slog.HandlerOptions{Level: slog.LevelDebug}))
			opts := append([]podcastindex.Option{podcastindex.WithBaseURL(upstream.URL)}, tc.opts...)
			h := httpapi.NewHandler(httpapi.WithSearcher(podcastindex.New(apiKey, secret, opts...)), httpapi.WithLogger(logger))

			rec := do(h, "/v1/search/podcasts?q="+query, "")
			if rec.Code != http.StatusBadGateway {
				t.Fatalf("status = %d, want 502", rec.Code)
			}
			out := rec.Body.String() + logs.String()
			for _, bad := range []string{apiKey, secret, query, "example.invalid", "127.0.0.1"} {
				if strings.Contains(out, bad) {
					t.Errorf("output leaks %q:\n%s", bad, out)
				}
			}
			if logs.Len() == 0 {
				t.Error("failure was not logged")
			}
		})
	}
}

func TestRedirectErrorDoesNotLeakKeyOrQuery(t *testing.T) {
	var followed atomic.Bool
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		followed.Store(true)
	}))
	defer other.Close()
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, other.URL+"/"+r.URL.Query().Get("q")+"/"+r.Header.Get("X-Auth-Key"), http.StatusFound)
	}))
	defer upstream.Close()
	var logs bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logs, nil))
	h := httpapi.NewHandler(httpapi.WithLogger(logger), httpapi.WithSearcher(
		podcastindex.New("REDIRKEY1", secret, podcastindex.WithBaseURL(upstream.URL))))

	rec := do(h, "/v1/search/podcasts?q=redirquery", "")
	if rec.Code != 502 {
		t.Fatalf("status = %d", rec.Code)
	}
	if followed.Load() {
		t.Error("client followed a redirect (would forward credentials)")
	}
	if out := logs.String() + rec.Body.String(); strings.Contains(out, "REDIRKEY1") || strings.Contains(out, "redirquery") {
		t.Errorf("leak: %s", out)
	}
}

func TestMalformedExplicitLimit(t *testing.T) {
	for _, raw := range []string{
		"q=x&limit=%zz", "q=x&limit=0;bad", "q=x&limit=1&limit=0", "q=x&limit=1&limit=2",
		"q=a&q=b", "q=x&%zz=1", "q=%zz", "q=x;limit=5",
	} {
		t.Run(raw, func(t *testing.T) {
			f := &fakeSearcher{}
			rec := do(httpapi.NewHandler(httpapi.WithSearcher(f)), "/v1/search/podcasts?"+raw, "")
			if rec.Code != 400 {
				t.Fatalf("status = %d, want 400", rec.Code)
			}
			if c := errorCode(t, rec); c != "invalid_request" {
				t.Errorf("code = %q", c)
			}
			if f.calls.Load() != 0 {
				t.Error("upstream called")
			}
		})
	}
}

func TestInvalidUpstreamEnvelopeIs502AndNotCached(t *testing.T) {
	var calls atomic.Int32
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		calls.Add(1)
		_, _ = w.Write([]byte(`{"status":"false","description":"Invalid API key"}`))
	}))
	defer upstream.Close()
	h := httpapi.NewHandler(httpapi.WithSearcher(podcastindex.New("k", secret, podcastindex.WithBaseURL(upstream.URL))))
	for i := 0; i < 2; i++ {
		if rec := do(h, "/v1/search/podcasts?q=x", ""); rec.Code != 502 {
			t.Fatalf("status = %d, want 502", rec.Code)
		}
	}
	if calls.Load() != 2 {
		t.Fatalf("upstream calls = %d, want 2 (failure must not be cached)", calls.Load())
	}
}

type ctxSearcher struct{ calls atomic.Int32 }

func (c *ctxSearcher) SearchByTerm(ctx context.Context, _ string, _ int) ([]podcastindex.Podcast, error) {
	c.calls.Add(1)
	if err := ctx.Err(); err != nil {
		return nil, errors.New("podcastindex: upstream failure: network error")
	}
	return nil, nil
}

func TestClientCancelIsNotAnUpstreamFailure(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logs, &slog.HandlerOptions{Level: slog.LevelInfo}))
	f := &ctxSearcher{}
	h := httpapi.NewHandler(httpapi.WithSearcher(f), httpapi.WithLogger(logger))

	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	req := httptest.NewRequest(http.MethodGet, "/v1/search/podcasts?q=x", nil).WithContext(ctx)
	h.ServeHTTP(httptest.NewRecorder(), req)

	if strings.Contains(logs.String(), "upstream failed") || logs.Len() != 0 {
		t.Errorf("cancel was logged: %s", logs.String())
	}
	// Nothing was cached: a live request reaches the searcher again.
	if rec := do(h, "/v1/search/podcasts?q=x", ""); rec.Code != 200 {
		t.Fatalf("status = %d", rec.Code)
	}
	if f.calls.Load() != 2 {
		t.Errorf("calls = %d, want 2", f.calls.Load())
	}
}

func TestRateLimitKeysIPv6By64AndMapsIPv4(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithRateLimit(2, time.Minute))
	get := func(remote string) int { return do(h, "/v1/search/podcasts?q=x", remote).Code }

	if get("[2001:db8:1:2::1]:1") != 200 || get("[2001:db8:1:2:ffff::9]:2") != 200 {
		t.Fatal("first two requests in one /64 should pass")
	}
	if got := get("[2001:db8:1:2:abcd::5]:3"); got != 429 {
		t.Errorf("same /64 third request = %d, want 429", got)
	}
	if got := get("[2001:db8:1:3::1]:1"); got != 200 {
		t.Errorf("other /64 = %d, want 200", got)
	}
	if get("192.0.2.7:1") != 200 || get("[::ffff:192.0.2.7]:2") != 200 {
		t.Fatal("IPv4 and IPv4-mapped share a budget of 2")
	}
	if got := get("192.0.2.7:3"); got != 429 {
		t.Errorf("IPv4 third request = %d, want 429", got)
	}
	if got := get("192.0.2.8:1"); got != 200 {
		t.Errorf("other IPv4 = %d, want 200", got)
	}
}
