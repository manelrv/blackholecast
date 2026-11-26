package httpapi_test

import (
	"context"
	"errors"
	"fmt"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
)

type fakeSubmitter struct {
	mu      sync.Mutex
	known   map[string]bool
	lookups []string
	adds    []string
	lookErr error
	addErr  error
}

func (f *fakeSubmitter) FeedKnown(_ context.Context, u string) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.lookups = append(f.lookups, u)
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
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			f := &fakeSubmitter{}
			e := newEnv(t, httpapi.WithSubmitter(f))
			tok := e.signIn("a@example.com", "d").AccessToken
			e.wantError(e.call("POST", "/v1/podcasts/submit", body, bearer(tok)), 400, "invalid_request")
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
		"https://a.example/token/key/secret/feed.xml",                     // path words are fine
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

func TestSubmitKnownAnswersEvenOverTheLimit(t *testing.T) {
	f := &fakeSubmitter{known: map[string]bool{"https://k.example/f.xml": true}}
	e := newEnv(t, httpapi.WithSubmitter(f))
	a := e.signIn("a@example.com", "d").AccessToken
	for i := 0; i < 20; i++ {
		wantStatus(t, e.submit(a, fmt.Sprintf("https://a.example/%d.xml", i)), "submitted")
	}
	wantStatus(t, e.submit(a, "https://k.example/f.xml"), "known")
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
