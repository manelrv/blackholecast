package admin_test

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/access"
	"blackholecast/server/internal/admin"
	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

const probeTeam = "https://team.cloudflareaccess.com"

type verifierRT func(*http.Request) (*http.Response, error)

func (f verifierRT) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func verifierFixture(t *testing.T, redirect bool) (*access.Verifier, func(time.Time) string, *[]string) {
	t.Helper()
	k, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	b64 := base64.RawURLEncoding.EncodeToString
	jwks, err := json.Marshal(map[string]any{"keys": []map[string]string{{"kid": "test-key", "kty": "RSA", "n": b64(k.N.Bytes()), "e": "AQAB"}}})
	if err != nil {
		t.Fatal(err)
	}
	var requests []string
	client := &http.Client{Transport: verifierRT(func(r *http.Request) (*http.Response, error) {
		requests = append(requests, r.URL.String())
		if redirect && r.URL.Host == "team.cloudflareaccess.com" {
			return &http.Response{StatusCode: 302, Header: http.Header{"Location": {"http://redirect.example/certs"}}, Body: http.NoBody}, nil
		}
		if r.URL.String() != probeTeam+"/cdn-cgi/access/certs" {
			return &http.Response{StatusCode: 503, Status: "503 Service Unavailable", Header: make(http.Header), Body: http.NoBody}, nil
		}
		return &http.Response{StatusCode: 200, Header: make(http.Header), Body: io.NopCloser(bytes.NewReader(jwks))}, nil
	})}
	v, err := access.NewVerifier(access.Config{TeamDomain: probeTeam, Audience: "test-aud", Emails: []string{"EDITOR@example.com"}, Client: client, Now: func() time.Time { return now }})
	if err != nil {
		t.Fatal(err)
	}
	token := func(iat time.Time) string {
		t.Helper()
		payload, err := json.Marshal(map[string]any{"iss": probeTeam, "aud": []string{"another-aud", "test-aud"}, "iat": iat.Unix(), "nbf": now.Add(-time.Minute).Unix(), "exp": now.Add(time.Hour).Unix(), "sub": "same-editor", "email": "editor@example.com"})
		if err != nil {
			t.Fatal(err)
		}
		input := b64([]byte(`{"alg":"RS256","kid":"test-key"}`)) + "." + b64(payload)
		digest := sha256.Sum256([]byte(input))
		signature, err := rsa.SignPKCS1v15(rand.Reader, k, crypto.SHA256, digest[:])
		if err != nil {
			t.Fatal(err)
		}
		return input + "." + b64(signature)
	}
	return v, token, &requests
}

func TestVerifierT2RejectsFutureIssuedAt(t *testing.T) {
	v, token, _ := verifierFixture(t, false)
	if _, err := v.Verify(context.Background(), token(now)); err != nil {
		t.Fatal(err)
	}
	if _, err := v.Verify(context.Background(), token(now.Add(20*time.Minute))); err != access.ErrInvalid {
		t.Errorf("iat twenty minutes ahead: got %v, want %v", err, access.ErrInvalid)
	}
}

func TestVerifierT2JWKSNeverFollowsRedirectOutsideTeam(t *testing.T) {
	v, token, requests := verifierFixture(t, true)
	if _, err := v.Verify(context.Background(), token(now)); err != access.ErrInvalid {
		t.Errorf("verification result = %v", err)
	}
	if len(*requests) != 1 || (*requests)[0] != probeTeam+"/cdn-cgi/access/certs" {
		t.Errorf("JWKS fetches = %v, want only the configured HTTPS URL", *requests)
	}
}

func verifierSite(t *testing.T, st store.AnnouncementStore, inv *httpapi.AnnouncementsInvalidator, logs io.Writer) (http.Handler, func(time.Time) string) {
	t.Helper()
	v, token, _ := verifierFixture(t, false)
	h, err := admin.New(admin.Config{Host: host, Store: st, Verifier: v, Now: func() time.Time { return now }, Invalidate: inv.Invalidate, Logger: slog.New(slog.NewTextHandler(logs, nil))})
	if err != nil {
		t.Fatal(err)
	}
	return h, token
}

func verifierRequest(h http.Handler, method, path, assertion string, data url.Values) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, strings.NewReader(data.Encode()))
	r.Host = host
	r.Header.Set(access.Header, assertion)
	if method == "POST" {
		r.Header.Set("Origin", "https://"+host)
		r.Header.Set("Sec-Fetch-Site", "same-origin")
		r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

func verifierCSRF(t *testing.T, h http.Handler, path, assertion string) string {
	t.Helper()
	r := verifierRequest(h, "GET", path, assertion, nil)
	m := csrfRe.FindStringSubmatch(r.Body.String())
	if r.Code != 200 || len(m) != 2 {
		t.Fatalf("GET %s: status=%d, missing CSRF field", path, r.Code)
	}
	return m[1]
}

func TestVerifierT2CSRFIsBoundToLoginSession(t *testing.T) {
	st := storetest.NewFake()
	h, assertion := verifierSite(t, st, &httpapi.AnnouncementsInvalidator{}, io.Discard)
	a := assertion(now.Add(-30 * time.Minute))
	b := assertion(now)
	first := verifierCSRF(t, h, "/announcements/new", a)
	second := verifierCSRF(t, h, "/announcements/new", b)
	if a == b || first == second {
		t.Fatal("separate logins by one publisher produced identical CSRF fields")
	}
}

func TestVerifierT2OutputAuditAndRejectedState(t *testing.T) {
	st := storetest.NewFake()
	var logs bytes.Buffer
	h, gen := verifierSite(t, st, &httpapi.AnnouncementsInvalidator{}, &logs)
	assertion := gen(now)
	form := goodForm(verifierCSRF(t, h, "/announcements/new", assertion))
	form.Set("title_en", `<Tag title="Title marker">`)
	form.Set("body_en", `Body marker </textarea> & more`)
	form.Set("link", `https://example.com/?q=link-marker&z=2`)
	if r := verifierRequest(h, "POST", "/announcements", assertion, form); r.Code != 303 || r.Header().Get("Location") != "/" {
		t.Fatalf("create: %d %q", r.Code, r.Header().Get("Location"))
	}
	id := form.Get("id")
	for _, page := range []struct {
		path    string
		escaped []string
	}{
		{"/", []string{"&lt;Tag"}},
		{"/announcements/" + id + "/edit", []string{"&lt;Tag", "&lt;/textarea&gt; &amp; more", "q=link-marker&amp;z=2"}},
	} {
		r := verifierRequest(h, "GET", page.path, assertion, nil)
		if r.Code != 200 || strings.Contains(r.Body.String(), `href="https://example.com`) {
			t.Fatalf("%s: %d or clickable stored link", page.path, r.Code)
		}
		for _, want := range page.escaped {
			if !strings.Contains(r.Body.String(), want) {
				t.Errorf("%s: missing %q", page.path, want)
			}
		}
	}
	snapshot := func() [32]byte {
		a, e := st.ListAnnouncements(context.Background())
		if e != nil {
			t.Fatal(e)
		}
		b, e := json.Marshal(a)
		if e != nil {
			t.Fatal(e)
		}
		return sha256.Sum256(b)
	}
	before := snapshot()
	form.Set("link", "http://example.com/status")
	r := verifierRequest(h, "POST", "/announcements/"+id, assertion, form)
	if r.Code != 422 || !strings.Contains(r.Body.String(), `id="err-link"`) {
		t.Errorf("http link edit: %d or missing link error", r.Code)
	}
	if got := snapshot(); got != before {
		t.Errorf("store changed after rejected edit: %x -> %x", before, got)
	}
	for _, p := range []struct {
		path, token, body string
		code              int
	}{
		{"/", "", "Forbidden\n", 403},
		{"/v1/announcements", assertion, "404 page not found\n", 404},
	} {
		r := verifierRequest(h, "GET", p.path, p.token, nil)
		if r.Code != p.code || r.Body.String() != p.body || r.Header().Get("Cache-Control") != "no-store" || r.Header().Get("Content-Security-Policy") == "" {
			t.Errorf("%s: %d, %q, %v", p.path, r.Code, r.Body.String(), r.Header())
		}
	}
	log := logs.String()
	// One audit line; the refused request adds its own "admin request refused".
	if strings.Count(log, "msg=\"announcement ") != 1 || !strings.Contains(log, "publisher=editor@example.com id="+id) {
		t.Errorf("audit = %q", log)
	}
	for _, marker := range []string{"Title marker", "Body marker", "link-marker"} {
		if strings.Contains(log, marker) {
			t.Errorf("audit logs %q", marker)
		}
	}
}

type verifierGatedStore struct {
	store.AnnouncementStore
	started, release chan struct{}
	once             sync.Once
}

func (s *verifierGatedStore) ListCurrentAnnouncements(ctx context.Context, n time.Time, q store.AnnouncementQuery) ([]store.Announcement, error) {
	a, err := s.AnnouncementStore.ListCurrentAnnouncements(ctx, n, q)
	first := false
	s.once.Do(func() { first = true })
	if first {
		close(s.started)
		<-s.release
	}
	return a, err
}

type verifierObservedContext struct {
	context.Context
	once   sync.Once
	joined chan struct{}
}

func (c *verifierObservedContext) Done() <-chan struct{} {
	c.once.Do(func() { close(c.joined) })
	return c.Context.Done()
}

func TestVerifierT2FirstPostPublishReadIsFresh(t *testing.T) {
	s := &verifierGatedStore{AnnouncementStore: storetest.NewFake(), started: make(chan struct{}), release: make(chan struct{})}
	var release sync.Once
	unblock := func() { release.Do(func() { close(s.release) }) }
	defer unblock()
	inv := &httpapi.AnnouncementsInvalidator{}
	api := httpapi.NewHandler(httpapi.WithAnnouncements(s), httpapi.WithAnnouncementsInvalidator(inv), httpapi.WithClock(func() time.Time { return now }))
	h, gen := verifierSite(t, s, inv, io.Discard)
	path := "/v1/announcements?platform=ios&build=18&lang=en"
	send := func(ctx context.Context) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		api.ServeHTTP(w, httptest.NewRequestWithContext(ctx, "GET", path, nil))
		return w
	}
	go send(context.Background())
	<-s.started
	assertion := gen(now)
	form := goodForm(verifierCSRF(t, h, "/announcements/new", assertion))
	form.Set("starts_at", "2026-12-18T12:00")
	form.Set("ends_at", "2026-12-18T14:00")
	if r := verifierRequest(h, "POST", "/announcements", assertion, form); r.Code != 303 {
		t.Fatalf("publish: %d %s", r.Code, r.Body)
	}
	ctx := &verifierObservedContext{Context: context.Background(), joined: make(chan struct{})}
	after := make(chan *httptest.ResponseRecorder, 1)
	go func() { after <- send(ctx) }()
	<-ctx.joined
	unblock()
	r := <-after
	if r.Code != 200 || !strings.Contains(r.Body.String(), form.Get("id")) {
		t.Errorf("first GET after successful publish: HTTP %d %s", r.Code, r.Body)
	}
	if r := send(context.Background()); r.Code != 200 || !strings.Contains(r.Body.String(), form.Get("id")) {
		t.Fatalf("following GET: HTTP %d %s", r.Code, r.Body)
	}
}

// A store error in the admin route must not be forwarded to the app API.
type verifierFailingList struct{ store.AnnouncementStore }

func (verifierFailingList) ListAnnouncements(context.Context) ([]store.Announcement, error) {
	return nil, context.DeadlineExceeded
}

func TestVerifierT2ReturnedAdminTimeoutIsContained(t *testing.T) {
	s := verifierFailingList{storetest.NewFake()}
	inv := &httpapi.AnnouncementsInvalidator{}
	api := httpapi.NewHandler(httpapi.WithAnnouncements(s), httpapi.WithAnnouncementsInvalidator(inv), httpapi.WithClock(func() time.Time { return now }))
	h, gen := verifierSite(t, s, inv, io.Discard)
	mux := admin.HostRouter(host, h, api)
	req := httptest.NewRequest("GET", "/v1/announcements", nil)
	req.Host = "api.example.com"
	before, after := httptest.NewRecorder(), httptest.NewRecorder()
	mux.ServeHTTP(before, req)
	failed := verifierRequest(mux, "GET", "/", gen(now), nil)
	mux.ServeHTTP(after, req)
	if failed.Code != 500 || failed.Body.String() != "Something went wrong. Try again.\n" || failed.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("admin error: %d %q %v", failed.Code, failed.Body, failed.Header())
	}
	if before.Code != 200 || after.Code != before.Code || after.Body.String() != before.Body.String() {
		t.Errorf("API before=%d %q after=%d %q", before.Code, before.Body, after.Code, after.Body)
	}
}

// slowList blocks until the request context ends; panicList panics.
type slowList struct{ store.AnnouncementStore }

func (slowList) ListAnnouncements(ctx context.Context) ([]store.Announcement, error) {
	<-ctx.Done()
	return nil, ctx.Err()
}

type panicList struct{ store.AnnouncementStore }

func (panicList) ListAnnouncements(context.Context) ([]store.Announcement, error) {
	panic("boom: postgres://secret")
}

func TestAdminRequestHasADeadlineAndAPanicIsContained(t *testing.T) {
	for name, st := range map[string]store.AnnouncementStore{
		"stuck store":     slowList{storetest.NewFake()},
		"panicking store": panicList{storetest.NewFake()},
	} {
		var logs bytes.Buffer
		v, gen, _ := verifierFixture(t, false)
		h, err := admin.New(admin.Config{Host: host, Store: st, Verifier: v, Now: func() time.Time { return now },
			Timeout: 100 * time.Millisecond, Logger: slog.New(slog.NewTextHandler(&logs, nil))})
		if err != nil {
			t.Fatal(err)
		}
		start := time.Now()
		r := verifierRequest(h, "GET", "/", gen(now), nil)
		if time.Since(start) > 3*time.Second {
			t.Errorf("%s: took %v", name, time.Since(start))
		}
		if r.Code != 500 || r.Body.String() != "Something went wrong. Try again.\n" || r.Header().Get("Cache-Control") != "no-store" ||
			strings.Contains(r.Body.String()+logs.String(), "secret") {
			t.Errorf("%s: %d %q log %q", name, r.Code, r.Body, logs.String())
		}
	}
}
