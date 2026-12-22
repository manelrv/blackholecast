package httpapi_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/podcastindex"
)

type fakeSubmitter struct {
	mu      sync.Mutex
	known   map[string]bool
	lookups []string
	adds    []string
	lookErr error
	addErr  error
	gate    chan struct{} // when set, FeedKnown waits for it to be closed
}

func (f *fakeSubmitter) FeedKnown(_ context.Context, u string) (bool, error) {
	f.mu.Lock()
	f.lookups = append(f.lookups, u)
	gate := f.gate
	f.mu.Unlock()
	if gate != nil {
		<-gate
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.known[u], f.lookErr
}

func (f *fakeSubmitter) AddFeed(_ context.Context, u string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.adds = append(f.adds, u)
	return f.addErr
}

func (f *fakeSubmitter) counts() (int, int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.lookups), len(f.adds)
}

func submitBody(u string) map[string]string { return map[string]string{"feed_url": u} }

func (e *env) submit(tok, u string) *httptest.ResponseRecorder {
	e.t.Helper()
	return e.call("POST", "/v1/podcasts/submit", submitBody(u), bearer(tok))
}

func wantStatus(t *testing.T, rec *httptest.ResponseRecorder, want string) {
	t.Helper()
	if rec.Code != 200 {
		t.Fatalf("status = %d %s", rec.Code, rec.Body)
	}
	if got := strings.TrimSpace(rec.Body.String()); got != `{"status":"`+want+`"}` {
		t.Fatalf("body = %s, want status %s", got, want)
	}
}

func TestSubmitNeedsABearerToken(t *testing.T) {
	f := &fakeSubmitter{}
	e := newEnv(t, httpapi.WithSubmitter(f))
	tok := e.signIn("a@example.com", "d").AccessToken
	for name, hdr := range map[string]map[string]string{
		"no header":   nil,
		"wrong token": bearer("nope"),
	} {
		t.Run(name, func(t *testing.T) {
			e.wantError(e.call("POST", "/v1/podcasts/submit", submitBody("https://a.example/f"), hdr), 401, "unauthorized")
		})
	}
	if rec := e.call("GET", "/v1/podcasts/submit", nil, bearer(tok)); rec.Code != 405 {
		t.Errorf("GET = %d, want 405", rec.Code)
	}
	if l, a := f.counts(); l+a != 0 {
		t.Error("upstream called without a session")
	}
}

func TestSubmitNeedsTheAppTokenToo(t *testing.T) {
	e := newEnv(t, httpapi.WithSubmitter(&fakeSubmitter{}), httpapi.WithAppToken("app-secret"))
	e.wantError(e.call("POST", "/v1/podcasts/submit", submitBody("https://a.example/f"), nil), 401, "unauthorized")
}

func TestSubmitUnavailableWithoutSubmitter(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	rec := e.submit(tok, "https://a.example/f")
	e.wantError(rec, 503, "submission_unavailable")
}

func TestSubmitValidation(t *testing.T) {
	cases := map[string]any{
		"not json":       "nope",
		"missing":        map[string]string{},
		"empty":          submitBody(""),
		"spaces":         submitBody("https://a.example/a b"),
		"relative":       submitBody("/feed.xml"),
		"no host":        submitBody("https:///feed"),
		"ftp":            submitBody("ftp://a.example/feed"),
		"file":           submitBody("file:///etc/passwd"),
		"userinfo":       submitBody("https://user:pw@a.example/feed"),
		"user only":      submitBody("https://user@a.example/feed"),
		"too long":       submitBody("https://a.example/" + strings.Repeat("a", 2100)),
		"token":          submitBody("https://a.example/feed?token=abc"),
		"key":            submitBody("https://a.example/feed?x=1&key=abc"),
		"auth":           submitBody("https://a.example/feed?auth=abc"),
		"secret":         submitBody("https://a.example/feed?secret=abc"),
		"sig":            submitBody("https://a.example/feed?sig=abc"),
		"signature":      submitBody("https://a.example/feed?signature=abc"),
		"password":       submitBody("https://a.example/feed?password=abc"),
		"pass":           submitBody("https://a.example/feed?pass=abc"),
		"user":           submitBody("https://a.example/feed?user=abc"),
		"uid":            submitBody("https://a.example/feed?uid=abc"),
		"id_token":       submitBody("https://a.example/feed?id_token=abc"),
		"upper":          submitBody("https://a.example/feed?TOKEN=abc"),
		"mixed":          submitBody("https://a.example/feed?Id_Token=abc"),
		"no value":       submitBody("https://a.example/feed?token"),
		"encoded name":   submitBody("https://a.example/feed?%74oken=abc"),
		"second of many": submitBody("https://a.example/feed?a=1&b=2&Signature=3"),
		"amz sig":        submitBody("https://b.s3.amazonaws.com/f.xml?X-Amz-Signature=abc"),
		"amz cred":       submitBody("https://b.s3.amazonaws.com/f.xml?X-Amz-Credential=abc"),
		"amz token":      submitBody("https://b.s3.amazonaws.com/f.xml?X-Amz-Security-Token=abc"),
		"aws key id":     submitBody("https://b.s3.amazonaws.com/f.xml?AWSAccessKeyId=abc&Expires=1"),
		"cf key pair":    submitBody("https://d.cloudfront.net/f.xml?Key-Pair-Id=K1"),
		"cf policy":      submitBody("https://d.cloudfront.net/f.xml?Policy=abc"),
		"expires+sig":    submitBody("https://a.example/f.xml?Expires=1&Signature=abc"),
		"expires+kpi":    submitBody("https://a.example/f.xml?expires=1&key-pair-id=K"),
		"gcs access id":  submitBody("https://storage.googleapis.com/b/f.xml?GoogleAccessId=a@b"),
		"goog sig":       submitBody("https://storage.googleapis.com/b/f.xml?X-Goog-Signature=abc"),
		"goog cred":      submitBody("https://storage.googleapis.com/b/f.xml?x-goog-credential=abc"),
		"azure sas":      submitBody("https://a.blob.core.windows.net/c/f.xml?sv=2022-11-02&se=2030-01-01&sp=r&sig=abc"),
		"se+sp+sig":      submitBody("https://a.example/f.xml?se=1&sp=r&SIG=abc"),
		"encoded amz":    submitBody("https://a.example/f.xml?X%2DAmz%2DSignature=abc"),
		"path private":   submitBody("https://a.example/private/abc/feed.xml"),
		"path token":     submitBody("https://a.example/feeds/token-abc.xml"),
		"path members":   submitBody("https://a.example/Members/abc.xml"),
		"supercast":      submitBody("https://show.supercast.com/feeds/abc"),
		"patreon":        submitBody("https://www.patreon.com/rss/creator"),
	}
	// What was refused before T11 (malformed, credentials, secret query names)
	// stays an invalid request; a valid URL with a private path word or on a
	// paid-feed host is a private feed (S7).
	private := map[string]bool{"path private": true, "path token": true, "path members": true, "supercast": true, "patreon": true}
	cases["ftp private path"] = submitBody("ftp://a.example/private/feed")
	cases["space private path"] = submitBody("https://a.example/private/a b")
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			f := &fakeSubmitter{}
			e := newEnv(t, httpapi.WithSubmitter(f))
			tok := e.signIn("a@example.com", "d").AccessToken
			want := "invalid_request"
			if private[name] {
				want = "private_feed"
			}
			e.wantError(e.call("POST", "/v1/podcasts/submit", body, bearer(tok)), 400, want)
			if l, a := f.counts(); l+a != 0 {
				t.Error("upstream called for an invalid request")
			}
		})
	}
}

func TestSubmitAcceptsPlainAndLookalikeQueries(t *testing.T) {
	for _, u := range []string{
		"https://a.example/feed.xml",
		"http://a.example/feed?format=rss&page=2",
		"https://a.example/feed?tokens=1&keyword=2&identity=3&passport=4", // names that merely contain a word
		"https://a.example/tokens/keyword/privateer/feed.xml",             // path words that merely contain a word
		"https://feeds.acast.com/public/shows/69779e4cf4b515342e3b249c",   // long public ids
		"https://a.example/feed?expires=1&sp=r&se=2&sv=3",                 // expiry-like names without a signature
	} {
		e := newEnv(t, httpapi.WithSubmitter(&fakeSubmitter{}))
		tok := e.signIn("a@example.com", "d").AccessToken
		wantStatus(t, e.submit(tok, u), "submitted")
	}
}

func TestSubmitKnownDoesNotAdd(t *testing.T) {
	u := "https://a.example/feed.xml"
	f := &fakeSubmitter{known: map[string]bool{u: true}}
	e := newEnv(t, httpapi.WithSubmitter(f))
	tok := e.signIn("a@example.com", "d").AccessToken
	wantStatus(t, e.submit(tok, u), "known")
	if l, a := f.counts(); l != 1 || a != 0 {
		t.Errorf("lookups, adds = %d, %d; want 1, 0", l, a)
	}
}

func TestSubmitUnknownIsAddedOnce(t *testing.T) {
	u := "https://a.example/feed.xml"
	f := &fakeSubmitter{}
	e := newEnv(t, httpapi.WithSubmitter(f))
	tok := e.signIn("a@example.com", "d").AccessToken
	wantStatus(t, e.submit(tok, u), "submitted")
	if len(f.adds) != 1 || f.adds[0] != u {
		t.Errorf("adds = %v", f.adds)
	}
}

func TestSubmitCachesFor24HoursAcrossUsers(t *testing.T) {
	u := "https://a.example/feed.xml"
	k := "https://b.example/known.xml"
	f := &fakeSubmitter{known: map[string]bool{k: true}}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	b := e.signIn("b@example.com", "d").AccessToken
	wantStatus(t, e.submit(a, u), "submitted")
	wantStatus(t, e.submit(b, u), "submitted")
	wantStatus(t, e.submit(a, k), "known")
	wantStatus(t, e.submit(a, k), "known")
	if l, ad := f.counts(); l != 2 || ad != 1 {
		t.Fatalf("lookups, adds = %d, %d; want 2, 1 (repeats served from the cache)", l, ad)
	}
	e.clock.advance(24*time.Hour + time.Second)
	a = e.signIn("a@example.com", "d").AccessToken // access tokens last 1 h
	wantStatus(t, e.submit(a, u), "submitted")
	if l, ad := f.counts(); l != 3 || ad != 2 {
		t.Fatalf("after expiry lookups, adds = %d, %d; want 3, 2", l, ad)
	}
}

func TestSubmitUpstreamErrorsAre503NotCachedNotCounted(t *testing.T) {
	u := "https://a.example/feed.xml"
	for name, f := range map[string]*fakeSubmitter{
		"lookup": {lookErr: errors.New("boom https://secret.example")},
		"add":    {addErr: errors.New("boom https://secret.example")},
	} {
		t.Run(name, func(t *testing.T) {
			e := newEnv(t, httpapi.WithSubmitter(f))
			tok := e.signIn("a@example.com", "d").AccessToken
			rec := e.submit(tok, u)
			e.wantError(rec, 503, "submission_unavailable")
			if strings.Contains(rec.Body.String(), "secret.example") || strings.Contains(e.logs.String(), "secret.example") {
				t.Error("upstream error text leaked")
			}
			f.lookErr, f.addErr = nil, nil
			wantStatus(t, e.submit(tok, u), "submitted") // failure was not cached
			// Not counted: the failed attempt kept no add reservation, so the
			// user still has all 20 adds (the success above used one).
			for i := 0; i < 19; i++ {
				wantStatus(t, e.submit(tok, fmt.Sprintf("https://a.example/n%d.xml", i)), "submitted")
			}
			e.wantError(e.submit(tok, "https://a.example/over.xml"), 429, "rate_limited")
		})
	}
}

func TestSubmitFailedAddsAreRefundedFromTheQuota(t *testing.T) {
	f := &fakeSubmitter{addErr: errors.New("boom")}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	for i := 0; i < 30; i++ { // more failures than the daily limit
		e.wantError(e.submit(a, fmt.Sprintf("https://a.example/%d.xml", i)), 503, "submission_unavailable")
	}
	f.mu.Lock()
	f.addErr = nil
	f.mu.Unlock()
	for i := 0; i < 20; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://a.example/ok%d.xml", i)), "submitted")
	}
}

func TestSubmitDisconnectDuringAddRefundsTheQuota(t *testing.T) {
	f := &fakeSubmitter{}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	f.mu.Lock()
	f.addErr = context.Canceled
	f.mu.Unlock()
	for i := 0; i < 25; i++ {
		e.submit(a, fmt.Sprintf("https://a.example/%d.xml", i)) // response is irrelevant: the client is gone
	}
	f.mu.Lock()
	f.addErr = nil
	f.mu.Unlock()
	for i := 0; i < 20; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://a.example/ok%d.xml", i)), "submitted")
	}
}

func TestSubmitConcurrentSameURLSharesOneLookupAndOneAdd(t *testing.T) {
	u := "https://a.example/feed.xml"
	f := &fakeSubmitter{gate: make(chan struct{})}
	e := newEnv(t, httpapi.WithSubmitter(f))
	toks := []string{
		e.signIn("a@example.com", "d").AccessToken,
		e.signIn("b@example.com", "d").AccessToken,
		e.signIn("c@example.com", "d").AccessToken,
	}
	const n = 12
	codes := make([]int, n)
	bodies := make([]string, n)
	var wg sync.WaitGroup
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			rec := e.callAsync("POST", "/v1/podcasts/submit", submitBody(u), bearer(toks[i%3]))
			codes[i], bodies[i] = rec.Code, strings.TrimSpace(rec.Body.String())
		}(i)
	}
	time.Sleep(150 * time.Millisecond) // let the requests pile up behind the gated lookup
	close(f.gate)
	wg.Wait()
	for i := 0; i < n; i++ {
		if codes[i] != 200 || bodies[i] != `{"status":"submitted"}` {
			t.Errorf("request %d = %d %s", i, codes[i], bodies[i])
		}
	}
	if l, a := f.counts(); l != 1 || a != 1 {
		t.Fatalf("lookups, adds = %d, %d; want 1, 1", l, a)
	}
	// Exactly one add was charged, to one user: the three users together can
	// still make 3*20-1 further adds, and each of at most 19 more for the charged one.
	total := 0
	for _, tok := range toks {
		for i := 0; ; i++ {
			rec := e.submit(tok, fmt.Sprintf("https://a.example/%d-%d.xml", total, i))
			if rec.Code == 429 {
				break
			}
			wantStatus(t, rec, "submitted")
			total++
		}
	}
	if total != 3*20-1 {
		t.Errorf("further adds = %d, want %d (one add charged in total)", total, 3*20-1)
	}
}

func TestSubmitWaitingRequestsRetryWhenTheLeaderIsRateLimited(t *testing.T) {
	// A is at the limit; B joins an in-flight request of A's and must be
	// answered on B's own allowance, not A's 429.
	f := &fakeSubmitter{}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	b := e.signIn("b@example.com", "d").AccessToken
	for i := 0; i < 20; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://a.example/%d.xml", i)), "submitted")
	}
	e.wantError(e.submit(a, "https://a.example/x.xml"), 429, "rate_limited")
	wantStatus(t, e.submit(b, "https://a.example/x.xml"), "submitted")
}

func TestSubmitChecksAllowanceBeforeTheLookup(t *testing.T) {
	f := &fakeSubmitter{known: map[string]bool{"https://k.example/f.xml": true}}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	for i := 0; i < 20; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://a.example/%d.xml", i)), "submitted")
	}
	l0, a0 := f.counts()
	rec := e.submit(a, "https://k.example/f.xml")
	e.wantError(rec, 429, "rate_limited")
	if rec.Header().Get("Retry-After") == "" {
		t.Error("no Retry-After")
	}
	if l, ad := f.counts(); l != l0 || ad != a0 {
		t.Errorf("upstream called for a user over the limit: lookups %d -> %d, adds %d -> %d", l0, l, a0, ad)
	}
	wantStatus(t, e.submit(a, "https://a.example/0.xml"), "submitted") // cached answers still served
}

func TestSubmitLookupBudgetPerUserPerRollingDay(t *testing.T) {
	known := map[string]bool{}
	for i := 0; i < 101; i++ {
		known[fmt.Sprintf("https://k.example/%d.xml", i)] = true
	}
	f := &fakeSubmitter{known: known}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	b := e.signIn("b@example.com", "d").AccessToken
	for i := 0; i < 100; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://k.example/%d.xml", i)), "known")
		e.clock.advance(10 * time.Second)
	}
	l0, _ := f.counts()
	rec := e.submit(a, "https://k.example/100.xml")
	e.wantError(rec, 429, "rate_limited")
	if rec.Header().Get("Retry-After") == "" {
		t.Error("no Retry-After")
	}
	if l, _ := f.counts(); l != l0 {
		t.Error("lookup made past the budget")
	}
	wantStatus(t, e.submit(a, "https://k.example/0.xml"), "known") // cache hit costs nothing
	wantStatus(t, e.submit(b, "https://k.example/100.xml"), "known")
	e.clock.advance(24*time.Hour - 1000*time.Second + time.Second)
	a = e.signIn("a@example.com", "d").AccessToken
	wantStatus(t, e.submit(a, "https://k.example/100.xml"), "known") // cached now: still fine
	wantStatus(t, e.submit(a, "https://k.example/101.xml"), "submitted")
}

func TestSubmitMalformedUpstreamNeverAdds(t *testing.T) {
	var adds int
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "POST" {
			adds++
		}
		_, _ = w.Write([]byte(`{"status":"true","feed":[]}`)) // not a recognised found or not-found envelope
	}))
	t.Cleanup(srv.Close)
	c := podcastindex.New("K", "S", podcastindex.WithBaseURL(srv.URL))
	e := newEnv(t, httpapi.WithSubmitter(podcastindex.NewSubmitter(c, c)))
	a := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.submit(a, "https://a.example/f.xml"), 503, "submission_unavailable")
	if adds != 0 {
		t.Errorf("add called %d times after a malformed lookup", adds)
	}
}

func TestSubmitLogsTheSanitizedFailureCategory(t *testing.T) {
	for name, tc := range map[string]struct {
		h    http.HandlerFunc
		want string
	}{
		"status":   {func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(500) }, "status 500"},
		"decode":   {func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("nope")) }, "decode"},
		"redirect": {func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/x", 302) }, "redirect"},
	} {
		t.Run(name, func(t *testing.T) {
			srv := httptest.NewServer(tc.h)
			t.Cleanup(srv.Close)
			c := podcastindex.New("K", "S", podcastindex.WithBaseURL(srv.URL))
			e := newEnv(t, httpapi.WithSubmitter(podcastindex.NewSubmitter(c, c)))
			a := e.signIn("a@example.com", "d").AccessToken
			e.wantError(e.submit(a, "https://private-host.example/f.xml"), 503, "submission_unavailable")
			logs := e.logs.String()
			if !strings.Contains(logs, "op=lookup") || !strings.Contains(logs, `reason="`+tc.want+`"`) && !strings.Contains(logs, "reason="+tc.want) {
				t.Errorf("logs lack op and reason %q: %s", tc.want, logs)
			}
			if strings.Contains(logs, "private-host") {
				t.Errorf("feed URL logged: %s", logs)
			}
		})
	}
}

func TestSubmitRateLimitPerUserPerRollingDay(t *testing.T) {
	f := &fakeSubmitter{}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	b := e.signIn("b@example.com", "d").AccessToken
	for i := 0; i < 20; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://a.example/%d.xml", i)), "submitted")
		e.clock.advance(time.Minute)
	}
	_, adds := f.counts()
	rec := e.submit(a, "https://a.example/over.xml")
	e.wantError(rec, 429, "rate_limited")
	if rec.Header().Get("Retry-After") == "" {
		t.Error("no Retry-After")
	}
	if _, now := f.counts(); now != adds {
		t.Error("add called past the limit")
	}
	wantStatus(t, e.submit(b, "https://a.example/over.xml"), "submitted") // other user unaffected
	// Rolling: the first submission leaves the window 24 h after it was made.
	e.clock.advance(24*time.Hour - 20*time.Minute + time.Second)
	a = e.signIn("a@example.com", "d").AccessToken // access tokens last 1 h
	wantStatus(t, e.submit(a, "https://a.example/again.xml"), "submitted")
	e.wantError(e.submit(a, "https://a.example/again2.xml"), 429, "rate_limited")
}

func TestSubmitKnownAndCachedDoNotCountTowardsTheLimit(t *testing.T) {
	known := map[string]bool{}
	for i := 0; i < 30; i++ {
		known[fmt.Sprintf("https://k.example/%d.xml", i)] = true
	}
	f := &fakeSubmitter{known: known}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	for i := 0; i < 30; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://k.example/%d.xml", i)), "known")
	}
	for i := 0; i < 20; i++ {
		wantStatus(t, e.submit(a, "https://a.example/same.xml"), "submitted") // one add, 19 cache hits
	}
	for i := 0; i < 19; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://n.example/%d.xml", i)), "submitted")
	}
	e.wantError(e.submit(a, "https://n.example/last.xml"), 429, "rate_limited")
}

func TestSubmitNeverLogsFeedURLs(t *testing.T) {
	f := &fakeSubmitter{}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	e.submit(a, "https://private-host.example/feed.xml")
	e.submit(a, "https://private-host.example/feed.xml?token=x")
	if strings.Contains(e.logs.String(), "private-host") {
		t.Errorf("feed URL logged: %s", e.logs)
	}
}

// callAsync is call without t.Fatal, for use from goroutines.
func (e *env) callAsync(method, path string, body any, hdr map[string]string) *httptest.ResponseRecorder {
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	req.RemoteAddr = "192.0.2.10:5555"
	req.Header.Set("Content-Type", "application/json")
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	e.h.ServeHTTP(rec, req)
	return rec
}
