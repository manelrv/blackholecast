package httpapi_test

import (
	"bytes"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
)

const testToken = "fake-app-token-for-tests"

func doWith(h http.Handler, target, remote string, hdr map[string]string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, target, nil)
	if remote != "" {
		req.RemoteAddr = remote
	}
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestAppTokenRules(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken))
	const path = "/v1/search/podcasts?q=x"
	cases := map[string]map[string]string{
		"missing":       nil,
		"wrong":         {"X-App-Token": "nope"},
		"prefix":        {"X-App-Token": testToken[:len(testToken)-1]},
		"longer":        {"X-App-Token": testToken + "x"},
		"empty":         {"X-App-Token": ""},
		"different key": {"Authorization": testToken},
	}
	for name, hdr := range cases {
		t.Run(name, func(t *testing.T) {
			rec := doWith(h, path, "", hdr)
			if rec.Code != http.StatusUnauthorized {
				t.Fatalf("status = %d, want 401", rec.Code)
			}
			if c := errorCode(t, rec); c != "unauthorized" {
				t.Errorf("code = %q, want unauthorized", c)
			}
			if strings.Contains(rec.Body.String(), testToken) {
				t.Error("body leaks the token")
			}
		})
	}
	if rec := doWith(h, path, "", map[string]string{"X-App-Token": testToken}); rec.Code != 200 {
		t.Errorf("correct token status = %d, want 200", rec.Code)
	}
	// Every /v1/* path is guarded, even unknown ones.
	if rec := doWith(h, "/v1/other", "", nil); rec.Code != 401 {
		t.Errorf("unknown /v1 path without token = %d, want 401", rec.Code)
	}
	if rec := doWith(h, "/health", "", nil); rec.Code != 200 {
		t.Errorf("/health without token = %d, want 200", rec.Code)
	}
}

func TestAppTokenUnsetAllowsRequests(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}))
	if rec := doWith(h, "/v1/search/podcasts?q=x", "", nil); rec.Code != 200 {
		t.Errorf("status = %d, want 200", rec.Code)
	}
	h = httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(""))
	if rec := doWith(h, "/v1/search/podcasts?q=x", "", nil); rec.Code != 200 {
		t.Errorf("empty token status = %d, want 200", rec.Code)
	}
}

func TestAppTokenNeverLogged(t *testing.T) {
	var buf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&buf, &slog.HandlerOptions{Level: slog.LevelDebug}))
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken), httpapi.WithLogger(logger))
	doWith(h, "/v1/search/podcasts?q=x", "", map[string]string{"X-App-Token": "wrong-" + testToken})
	doWith(h, "/v1/search/podcasts?q=x", "", map[string]string{"X-App-Token": testToken})
	if strings.Contains(buf.String(), testToken) {
		t.Errorf("log leaks the token: %q", buf.String())
	}
}

// A rejected token is logged with a fixed message (no token, no query), so a
// deployment whose app token does not match the builds is visible.
func TestAppTokenRejectionIsLogged(t *testing.T) {
	var buf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&buf, &slog.HandlerOptions{Level: slog.LevelDebug}))
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken), httpapi.WithLogger(logger))
	doWith(h, "/v1/search/podcasts?q=secretquery", "", map[string]string{"X-App-Token": "wrong-value"})
	out := buf.String()
	if !strings.Contains(out, "app token rejected") {
		t.Fatalf("no rejection log line: %q", out)
	}
	for _, leak := range []string{"wrong-value", "secretquery", testToken} {
		if strings.Contains(out, leak) {
			t.Errorf("log leaks %q: %q", leak, out)
		}
	}
}

// The rejection line says why, with a fixed value: no header at all, or a
// header that does not match (a wrong value, or more than one).
func TestAppTokenRejectionReason(t *testing.T) {
	cases := map[string]struct {
		header []string
		want   string
	}{
		"no header":       {nil, "reason=missing"},
		"wrong value":     {[]string{"wrong-value"}, "reason=mismatch"},
		"repeated header": {[]string{testToken, testToken}, "reason=mismatch"},
	}
	for name, c := range cases {
		t.Run(name, func(t *testing.T) {
			var buf bytes.Buffer
			logger := slog.New(slog.NewTextHandler(&buf, &slog.HandlerOptions{Level: slog.LevelDebug}))
			h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken), httpapi.WithLogger(logger))
			req := httptest.NewRequest(http.MethodGet, "/v1/search/podcasts?q=x", nil)
			for _, v := range c.header {
				req.Header.Add("X-App-Token", v)
			}
			h.ServeHTTP(httptest.NewRecorder(), req)
			out := buf.String()
			if !strings.Contains(out, "app token rejected") || !strings.Contains(out, c.want) {
				t.Errorf("log = %q, want a rejection line with %s", out, c.want)
			}
			if strings.Contains(out, "wrong-value") || strings.Contains(out, testToken) {
				t.Errorf("log leaks a token: %q", out)
			}
		})
	}
}

// Rejection lines are capped across all clients: at most 10 per minute, then
// one summary line for the rest of that minute (the 401s are still answered).
func TestAppTokenRejectionLogIsCapped(t *testing.T) {
	var buf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&buf, &slog.HandlerOptions{Level: slog.LevelDebug}))
	now := time.Unix(1_000_000, 0)
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken),
		httpapi.WithLogger(logger), httpapi.WithRateLimit(1000, time.Minute),
		httpapi.WithClock(func() time.Time { return now }))
	count := func() (rejected, summaries int) {
		for _, line := range strings.Split(buf.String(), "\n") {
			switch {
			case strings.Contains(line, "app token rejected"):
				rejected++
			case strings.Contains(line, "app token rejections suppressed"):
				summaries++
			}
		}
		return
	}
	for i := 0; i < 40; i++ {
		// Different clients: the cap is global, not per client.
		remote := "192.0.2." + strconv.Itoa(i+1) + ":1"
		if c := doWith(h, "/v1/search/podcasts?q=x", remote, nil).Code; c != 401 {
			t.Fatalf("request %d = %d, want 401", i, c)
		}
	}
	if r, s := count(); r != 10 || s != 1 {
		t.Fatalf("first minute: %d rejection lines and %d summaries, want 10 and 1\n%s", r, s, buf.String())
	}
	now = now.Add(61 * time.Second)
	for i := 0; i < 15; i++ {
		doWith(h, "/v1/search/podcasts?q=x", "198.51.100."+strconv.Itoa(i+1)+":1", nil)
	}
	if r, s := count(); r != 20 || s != 2 {
		t.Fatalf("second minute: %d rejection lines and %d summaries in total, want 20 and 2", r, s)
	}
}

// Unauthenticated floods are throttled by their own budget and never consume
// the budget of authenticated requests from the same client.
func TestAuthFailuresAreRateLimitedSeparately(t *testing.T) {
	now := time.Unix(1_000_000, 0)
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken),
		httpapi.WithRateLimit(2, time.Minute), httpapi.WithClock(func() time.Time { return now }))
	const path = "/v1/search/podcasts?q=x"
	for i := 0; i < 2; i++ {
		if c := doWith(h, path, "192.0.2.1:1", nil).Code; c != 401 {
			t.Fatalf("bad request %d = %d, want 401", i+1, c)
		}
	}
	rec := doWith(h, path, "192.0.2.1:1", nil)
	if rec.Code != 429 || errorCode(t, rec) != "rate_limited" || rec.Header().Get("Retry-After") == "" {
		t.Fatalf("flood not throttled: %d %q", rec.Code, rec.Body.String())
	}
	good := map[string]string{"X-App-Token": testToken}
	for i := 0; i < 2; i++ {
		if c := doWith(h, path, "192.0.2.1:1", good).Code; c != 200 {
			t.Fatalf("valid request %d after flood = %d, want 200 (budget untouched)", i+1, c)
		}
	}
	if c := doWith(h, path, "192.0.2.1:1", good).Code; c != 429 {
		t.Errorf("valid request over budget = %d, want 429", c)
	}
}

func TestCFConnectingIPTrustedOnlyWhenEnabled(t *testing.T) {
	const path = "/v1/search/podcasts?q=x"
	peer := "10.0.0.1:1" // the tunnel / proxy
	cf := func(ip string) map[string]string { return map[string]string{"CF-Connecting-IP": ip} }

	t.Run("enabled: header is the key", func(t *testing.T) {
		h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithRateLimit(1, time.Minute), httpapi.WithTrustCFConnectingIP(true))
		if c := doWith(h, path, peer, cf("203.0.113.1")).Code; c != 200 {
			t.Fatalf("first = %d", c)
		}
		if c := doWith(h, path, peer, cf("203.0.113.2")).Code; c != 200 {
			t.Errorf("other header IP = %d, want 200", c)
		}
		if c := doWith(h, path, peer, cf("203.0.113.1")).Code; c != 429 {
			t.Errorf("same header IP = %d, want 429", c)
		}
	})
	t.Run("disabled: header ignored", func(t *testing.T) {
		for _, h := range []http.Handler{
			httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithRateLimit(1, time.Minute)),
			httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithRateLimit(1, time.Minute), httpapi.WithTrustCFConnectingIP(false)),
		} {
			if c := doWith(h, path, peer, cf("203.0.113.1")).Code; c != 200 {
				t.Fatalf("first = %d", c)
			}
			if c := doWith(h, path, peer, cf("203.0.113.2")).Code; c != 429 {
				t.Errorf("spoofed other header IP = %d, want 429 (shared peer budget)", c)
			}
		}
	})
	t.Run("invalid or missing header falls back to the peer", func(t *testing.T) {
		for _, bad := range []string{"", "not-an-ip", "203.0.113.1, 198.51.100.1", "203.0.113.1:80"} {
			h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithRateLimit(1, time.Minute), httpapi.WithTrustCFConnectingIP(true))
			if c := doWith(h, path, peer, cf(bad)).Code; c != 200 {
				t.Fatalf("%q first = %d", bad, c)
			}
			if c := doWith(h, path, peer, cf(bad)).Code; c != 429 {
				t.Errorf("%q second = %d, want 429 (peer key)", bad, c)
			}
			if c := doWith(h, path, "10.0.0.9:1", nil).Code; c != 200 {
				t.Errorf("%q other peer = %d, want 200", bad, c)
			}
		}
	})
	t.Run("IPv6 header keyed by /64, IPv4-mapped unmapped", func(t *testing.T) {
		h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithRateLimit(2, time.Minute), httpapi.WithTrustCFConnectingIP(true))
		if doWith(h, path, peer, cf("2001:db8:1:2::1")).Code != 200 || doWith(h, path, peer, cf("2001:db8:1:2:ffff::9")).Code != 200 {
			t.Fatal("two requests in one /64 should pass")
		}
		if c := doWith(h, path, peer, cf("2001:db8:1:2:abcd::5")).Code; c != 429 {
			t.Errorf("same /64 third = %d, want 429", c)
		}
		if c := doWith(h, path, peer, cf("2001:db8:1:3::1")).Code; c != 200 {
			t.Errorf("other /64 = %d, want 200", c)
		}
		if doWith(h, path, peer, cf("192.0.2.7")).Code != 200 || doWith(h, path, peer, cf("::ffff:192.0.2.7")).Code != 200 {
			t.Fatal("IPv4 and mapped share a budget of 2")
		}
		if c := doWith(h, path, peer, cf("192.0.2.7")).Code; c != 429 {
			t.Errorf("IPv4 third = %d, want 429", c)
		}
	})
	t.Run("auth failures use the header key too", func(t *testing.T) {
		h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken),
			httpapi.WithRateLimit(1, time.Minute), httpapi.WithTrustCFConnectingIP(true))
		if c := doWith(h, path, peer, cf("203.0.113.1")).Code; c != 401 {
			t.Fatalf("first = %d", c)
		}
		if c := doWith(h, path, peer, cf("203.0.113.1")).Code; c != 429 {
			t.Errorf("same client = %d, want 429", c)
		}
		if c := doWith(h, path, peer, cf("203.0.113.2")).Code; c != 401 {
			t.Errorf("other client = %d, want 401", c)
		}
	})
}

func TestNoncanonicalPathsIntoV1RequireToken(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken))
	s := httptest.NewServer(h)
	defer s.Close()
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	for _, p := range []string{
		"/x/../v1/search/podcasts?q=x",
		"//v1/search/podcasts?q=x",
		"/v1/./search/podcasts?q=x",
		"/v1//search/podcasts?q=x",
		"/./v1/search/podcasts?q=x",
		"/v1",
		"/v1/",
		"/x/..//v1/search/podcasts?q=x",
	} {
		t.Run(p, func(t *testing.T) {
			req, _ := http.NewRequest(http.MethodGet, s.URL+p, nil)
			resp, err := client.Do(req)
			if err != nil {
				t.Fatal(err)
			}
			resp.Body.Close()
			if resp.StatusCode != http.StatusUnauthorized {
				t.Errorf("status = %d, want 401 (Location %q)", resp.StatusCode, resp.Header.Get("Location"))
			}
		})
	}
	// Paths that never reach /v1 stay unguarded.
	req, _ := http.NewRequest(http.MethodGet, s.URL+"/x/../health", nil)
	resp, err := client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode == http.StatusUnauthorized {
		t.Error("/x/../health must not require a token")
	}
}

func TestMultipleAppTokenHeadersRejected(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(testToken))
	req := httptest.NewRequest(http.MethodGet, "/v1/search/podcasts?q=x", nil)
	req.Header.Add("X-App-Token", testToken)
	req.Header.Add("X-App-Token", testToken)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != 401 || errorCode(t, rec) != "unauthorized" {
		t.Errorf("duplicate header: %d %q", rec.Code, rec.Body.String())
	}
	req = httptest.NewRequest(http.MethodGet, "/v1/search/podcasts?q=x", nil)
	req.Header.Add("X-App-Token", "wrong")
	req.Header.Add("X-App-Token", testToken)
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != 401 {
		t.Errorf("wrong+right: %d", rec.Code)
	}
}

func TestCFConnectingIPMustBeSingleBareIP(t *testing.T) {
	const path = "/v1/search/podcasts?q=x"
	peer := "10.0.0.1:1"
	for name, vals := range map[string][]string{
		"two headers": {"203.0.113.1", "203.0.113.2"},
		"zone":        {"fe80::1%eth0"},
		"zone global": {"2001:db8::1%eth0"},
	} {
		t.Run(name, func(t *testing.T) {
			h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithRateLimit(1, time.Minute), httpapi.WithTrustCFConnectingIP(true))
			send := func(remote string) int {
				req := httptest.NewRequest(http.MethodGet, path, nil)
				req.RemoteAddr = remote
				for _, v := range vals {
					req.Header.Add("CF-Connecting-IP", v)
				}
				rec := httptest.NewRecorder()
				h.ServeHTTP(rec, req)
				return rec.Code
			}
			if send(peer) != 200 {
				t.Fatal("first")
			}
			if c := send(peer); c != 429 {
				t.Errorf("second = %d, want 429 (peer key)", c)
			}
			// A different peer with the same bad header is a different client.
			if c := send("10.0.0.2:1"); c != 200 {
				t.Errorf("other peer = %d, want 200", c)
			}
		})
	}
}
