package httpapi_test

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/store/storetest"
)

var t0 = time.Date(2026, 11, 20, 12, 0, 0, 0, time.UTC)

type testClock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *testClock) now() time.Time { c.mu.Lock(); defer c.mu.Unlock(); return c.t }
func (c *testClock) advance(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

// fakeMailer records every attempted message, delivered or not.
type fakeMailer struct {
	mu   sync.Mutex
	sent []mailer.Message
	err  error
}

func (m *fakeMailer) Send(_ context.Context, msg mailer.Message) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.sent = append(m.sent, msg)
	return m.err
}

func (m *fakeMailer) count() int { m.mu.Lock(); defer m.mu.Unlock(); return len(m.sent) }

func (m *fakeMailer) last(t *testing.T) mailer.Message {
	t.Helper()
	m.mu.Lock()
	defer m.mu.Unlock()
	if len(m.sent) == 0 {
		t.Fatal("no email was sent")
	}
	return m.sent[len(m.sent)-1]
}

var sixDigits = regexp.MustCompile(`\b\d{6}\b`)

func (m *fakeMailer) lastCode(t *testing.T) string {
	t.Helper()
	code := sixDigits.FindString(m.last(t).Text)
	if code == "" {
		t.Fatalf("no 6-digit code in %q", m.last(t).Text)
	}
	return code
}

type env struct {
	t     *testing.T
	h     http.Handler
	st    *storetest.Fake
	mail  *fakeMailer
	clock *testClock
	logs  *bytes.Buffer
}

func newEnv(t *testing.T, opts ...httpapi.Option) *env {
	t.Helper()
	e := &env{t: t, st: storetest.NewFake(), mail: &fakeMailer{}, clock: &testClock{t: t0}, logs: &bytes.Buffer{}}
	logger := slog.New(slog.NewTextHandler(e.logs, &slog.HandlerOptions{Level: slog.LevelDebug}))
	all := append([]httpapi.Option{
		httpapi.WithStore(e.st), httpapi.WithTranscripts(e.st), httpapi.WithMailer(e.mail), httpapi.WithClock(e.clock.now), httpapi.WithLogger(logger),
	}, opts...)
	e.h = httpapi.NewHandler(all...)
	return e
}

func (e *env) call(method, path string, body any, hdr map[string]string) *httptest.ResponseRecorder {
	e.t.Helper()
	var rd *bytes.Reader
	switch b := body.(type) {
	case nil:
		rd = bytes.NewReader(nil)
	case string:
		rd = bytes.NewReader([]byte(b))
	default:
		raw, err := json.Marshal(b)
		if err != nil {
			e.t.Fatal(err)
		}
		rd = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, rd)
	req.RemoteAddr = "192.0.2.10:5555"
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	e.h.ServeHTTP(rec, req)
	return rec
}

func bearer(tok string) map[string]string { return map[string]string{"Authorization": "Bearer " + tok} }

type tokenResp struct {
	AccessToken     string    `json:"access_token"`
	AccessExpiresAt time.Time `json:"access_expires_at"`
	RefreshToken    string    `json:"refresh_token"`
	User            struct {
		ID, Email string
		CreatedAt time.Time `json:"created_at"`
	} `json:"user"`
}

func decode[T any](t *testing.T, rec *httptest.ResponseRecorder) T {
	t.Helper()
	var v T
	if err := json.Unmarshal(rec.Body.Bytes(), &v); err != nil {
		t.Fatalf("not JSON (%d): %q", rec.Code, rec.Body.String())
	}
	return v
}

func (e *env) requestCode(email string) *httptest.ResponseRecorder {
	return e.call("POST", "/v1/auth/code", map[string]string{"email": email}, nil)
}

// signIn requests a code and exchanges it.
func (e *env) signIn(email, device string) tokenResp {
	e.t.Helper()
	if rec := e.requestCode(email); rec.Code != 202 {
		e.t.Fatalf("code request = %d %s", rec.Code, rec.Body)
	}
	rec := e.call("POST", "/v1/auth/token", map[string]string{"email": email, "code": e.mail.lastCode(e.t), "device_name": device}, nil)
	if rec.Code != 200 {
		e.t.Fatalf("token exchange = %d %s", rec.Code, rec.Body)
	}
	return decode[tokenResp](e.t, rec)
}

func (e *env) wantError(rec *httptest.ResponseRecorder, status int, code string) {
	e.t.Helper()
	if rec.Code != status {
		e.t.Fatalf("status = %d, want %d (%s)", rec.Code, status, rec.Body)
	}
	if got := errorCode(e.t, rec); got != code {
		e.t.Fatalf("error code = %q, want %q", got, code)
	}
}

// ---- POST /v1/auth/code ----

func TestCodeRequestSendsMailAndAnswers202(t *testing.T) {
	e := newEnv(t)
	rec := e.requestCode("  Ana@Example.COM ")
	if rec.Code != 202 || rec.Body.Len() != 0 {
		t.Fatalf("status = %d body %q, want 202 and no body", rec.Code, rec.Body)
	}
	m := e.mail.last(t)
	if m.To != "ana@example.com" {
		t.Errorf("To = %q, want the normalized address", m.To)
	}
	code := e.mail.lastCode(t)
	if len(code) != 6 || !strings.Contains(m.Subject, code) || m.HTML == "" || !strings.Contains(m.HTML, code) {
		t.Errorf("message = %+v", m)
	}
	if m.IdempotencyKey == "" {
		t.Error("missing idempotency key")
	}
	e.requestCode("ana@example.com")
	if e.mail.sent[1].IdempotencyKey == m.IdempotencyKey {
		t.Error("two codes share an idempotency key")
	}
}

func TestCodeRequestAnswersTheSameForKnownAndUnknownAccounts(t *testing.T) {
	e := newEnv(t)
	e.signIn("known@example.com", "d")
	a, b := e.requestCode("known@example.com"), e.requestCode("stranger@example.com")
	if a.Code != 202 || b.Code != 202 || a.Body.String() != b.Body.String() {
		t.Errorf("known: %d %q, unknown: %d %q", a.Code, a.Body, b.Code, b.Body)
	}
}

func TestCodeRequestRejectsMalformedInput(t *testing.T) {
	cases := map[string]any{
		"not json":       "{nope",
		"empty body":     nil,
		"empty object":   map[string]string{},
		"empty email":    map[string]string{"email": ""},
		"blank email":    map[string]string{"email": "   "},
		"no at":          map[string]string{"email": "ana.example.com"},
		"no domain dot":  map[string]string{"email": "ana@localhost"},
		"two ats":        map[string]string{"email": "a@@example.com"},
		"space":          map[string]string{"email": "a b@example.com"},
		"display name":   map[string]string{"email": "Ana <ana@example.com>"},
		"too long":       map[string]string{"email": strings.Repeat("a", 250) + "@example.com"},
		"control char":   map[string]string{"email": "a\u0000@example.com"},
		"email not text": map[string]any{"email": 42},
		"oversized body": map[string]string{"email": "ana@example.com", "locale": strings.Repeat("x", 10000)},
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			e := newEnv(t)
			e.wantError(e.call("POST", "/v1/auth/code", body, nil), 400, "invalid_request")
			if e.mail.count() != 0 {
				t.Error("an email was sent")
			}
			if _, codes, _, _ := e.st.Counts(); codes != 0 {
				t.Error("a code was stored")
			}
		})
	}
}

func TestCodeEmailLocale(t *testing.T) {
	cases := map[string]string{
		"en": "Your BlackholeCast code: ", "es": "Tu código de BlackholeCast: ", "ca": "El teu codi de BlackholeCast: ",
		"es-ES": "Tu código de BlackholeCast: ", "": "Your BlackholeCast code: ", "fr": "Your BlackholeCast code: ",
	}
	for locale, prefix := range cases {
		t.Run("locale "+locale, func(t *testing.T) {
			e := newEnv(t)
			if rec := e.call("POST", "/v1/auth/code", map[string]string{"email": "a@example.com", "locale": locale}, nil); rec.Code != 202 {
				t.Fatalf("status = %d", rec.Code)
			}
			if got := e.mail.last(t).Subject; !strings.HasPrefix(got, prefix) {
				t.Errorf("subject = %q, want prefix %q", got, prefix)
			}
		})
	}
}

func TestNewCodeInvalidatesEarlierCodes(t *testing.T) {
	e := newEnv(t)
	e.requestCode("a@example.com")
	first := e.mail.lastCode(t)
	e.requestCode("a@example.com")
	second := e.mail.lastCode(t)
	if first == second { // 1 in a million; the tokens below would be ambiguous
		t.Skip("same random code twice")
	}
	rec := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": first}, nil)
	e.wantError(rec, 400, "invalid_code")
	if rec := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": second}, nil); rec.Code != 200 {
		t.Errorf("newest code = %d %s", rec.Code, rec.Body)
	}
}

func TestCodeRequestPerEmailLimit(t *testing.T) {
	e := newEnv(t, httpapi.WithCodeRateLimits(5, 1000, time.Hour))
	for i := 0; i < 5; i++ {
		if rec := e.requestCode("a@example.com"); rec.Code != 202 {
			t.Fatalf("request %d = %d", i+1, rec.Code)
		}
		e.clock.advance(time.Minute)
	}
	rec := e.requestCode("A@Example.com") // same address, other spelling
	e.wantError(rec, 429, "rate_limited")
	if rec.Header().Get("Retry-After") != "3300" { // oldest code was 5 minutes ago
		t.Errorf("Retry-After = %q, want 3300", rec.Header().Get("Retry-After"))
	}
	if e.mail.count() != 5 {
		t.Errorf("mails = %d, want 5 (the limited request sends nothing)", e.mail.count())
	}
	if rec := e.requestCode("b@example.com"); rec.Code != 202 {
		t.Errorf("another address = %d, want 202", rec.Code)
	}
	e.clock.advance(56 * time.Minute)
	if rec := e.requestCode("a@example.com"); rec.Code != 202 {
		t.Errorf("after the window = %d, want 202", rec.Code)
	}
}

func TestCodeRequestPerIPLimit(t *testing.T) {
	e := newEnv(t, httpapi.WithCodeRateLimits(100, 3, time.Hour), httpapi.WithTrustCFConnectingIP(true))
	from := func(ip, email string) *httptest.ResponseRecorder {
		return e.call("POST", "/v1/auth/code", map[string]string{"email": email}, map[string]string{"CF-Connecting-IP": ip})
	}
	for i := 0; i < 3; i++ {
		if rec := from("203.0.113.1", "u"+string(rune('a'+i))+"@example.com"); rec.Code != 202 {
			t.Fatalf("request %d = %d", i+1, rec.Code)
		}
	}
	rec := from("203.0.113.1", "other@example.com")
	e.wantError(rec, 429, "rate_limited")
	if rec.Header().Get("Retry-After") == "" {
		t.Error("missing Retry-After")
	}
	if rec := from("203.0.113.2", "other@example.com"); rec.Code != 202 {
		t.Errorf("another IP = %d, want 202", rec.Code)
	}
	e.clock.advance(time.Hour)
	if rec := from("203.0.113.1", "other@example.com"); rec.Code != 202 {
		t.Errorf("after the window = %d, want 202", rec.Code)
	}
}

func TestCodeRequestMailFailureLeavesNoUsableCode(t *testing.T) {
	e := newEnv(t)
	e.requestCode("a@example.com") // an earlier, valid code
	e.mail.err = &mailer.Error{Kind: "status", Status: 500}
	e.wantError(e.requestCode("a@example.com"), 503, "mail_failed")
	attempted := e.mail.lastCode(t)
	rec := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": attempted}, nil)
	e.wantError(rec, 400, "invalid_code")
	// The earlier code was replaced by the failed request: nothing usable is left.
	if _, _, sessions, _ := e.st.Counts(); sessions != 0 {
		t.Errorf("sessions = %d", sessions)
	}
	e.mail.err = nil
	e.requestCode("a@example.com")
	if rec := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": e.mail.lastCode(t)}, nil); rec.Code != 200 {
		t.Errorf("recovery after the provider came back = %d", rec.Code)
	}
}

func TestCodeRequestWithoutMailerIs503MailUnavailable(t *testing.T) {
	st := storetest.NewFake()
	h := httpapi.NewHandler(httpapi.WithStore(st))
	rec := httptest.NewRecorder()
	req := httptest.NewRequest("POST", "/v1/auth/code", strings.NewReader(`{"email":"a@example.com"}`))
	h.ServeHTTP(rec, req)
	if rec.Code != 503 || errorCode(t, rec) != "mail_unavailable" {
		t.Fatalf("status = %d %s", rec.Code, rec.Body)
	}
	if _, codes, _, _ := st.Counts(); codes != 0 {
		t.Error("a code was stored without a way to send it")
	}
}

func TestMissingMailerIs503BeforeAnyRateLimit(t *testing.T) {
	st := storetest.NewFake()
	h := httpapi.NewHandler(httpapi.WithStore(st), httpapi.WithCodeRateLimits(5, 1, time.Hour))
	for i := 0; i < 3; i++ { // the per-IP budget is 1: it must not be spent, nor answer 429
		for _, body := range []string{`{"email":"a@example.com"}`, `{"email":"nope"}`, `{`} {
			rec := httptest.NewRecorder()
			h.ServeHTTP(rec, httptest.NewRequest("POST", "/v1/auth/code", strings.NewReader(body)))
			if rec.Code != 503 || errorCode(t, rec) != "mail_unavailable" {
				t.Fatalf("body %q: status = %d %s, want 503 mail_unavailable", body, rec.Code, rec.Body)
			}
		}
	}
	if _, codes, _, _ := st.Counts(); codes != 0 {
		t.Error("a code was stored")
	}
}

// The code is not usable while the provider has not accepted the mail.
func TestCodeIsInactiveUntilTheProviderAccepts(t *testing.T) {
	e := newEnv(t)
	var during int
	m := failingDelivery(func(msg mailer.Message) error {
		rec := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": sixDigits.FindString(msg.Text)}, nil)
		during = rec.Code
		return nil
	})
	e.h = httpapi.NewHandler(httpapi.WithStore(e.st), httpapi.WithMailer(m), httpapi.WithClock(e.clock.now))
	if rec := e.requestCode("a@example.com"); rec.Code != 202 {
		t.Fatalf("code request = %d", rec.Code)
	}
	if during != 400 {
		t.Errorf("exchange during the send = %d, want 400 (not active yet)", during)
	}
}

func TestActivationFailureIs500AndLeavesNoUsableCode(t *testing.T) {
	e := newEnv(t)
	var sent string
	m := failingDelivery(func(msg mailer.Message) error {
		sent = sixDigits.FindString(msg.Text)
		e.st.FailNext(context.DeadlineExceeded) // hits ActivateLoginCode
		return nil
	})
	e.h = httpapi.NewHandler(httpapi.WithStore(e.st), httpapi.WithMailer(m), httpapi.WithClock(e.clock.now))
	e.wantError(e.requestCode("a@example.com"), 500, "internal_error")
	e.wantError(e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": sent}, nil), 400, "invalid_code")
}

// ---- POST /v1/auth/token ----

func TestTokenExchangeSuccess(t *testing.T) {
	e := newEnv(t)
	e.requestCode("Ana@Example.com")
	rec := e.call("POST", "/v1/auth/token", map[string]string{"email": " ANA@example.com ", "code": e.mail.lastCode(t), "device_name": "Ana's phone"}, nil)
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "application/json" {
		t.Fatalf("status = %d %s", rec.Code, rec.Body)
	}
	tr := decode[tokenResp](t, rec)
	if tr.AccessToken == "" || tr.RefreshToken == "" || tr.AccessToken == tr.RefreshToken {
		t.Errorf("tokens = %q %q", tr.AccessToken, tr.RefreshToken)
	}
	if len(tr.AccessToken) < 43 || strings.ContainsAny(tr.AccessToken+tr.RefreshToken, "+/= ") {
		t.Errorf("tokens must be 32 random bytes in base64url: %q", tr.AccessToken)
	}
	if !tr.AccessExpiresAt.Equal(t0.Add(time.Hour)) {
		t.Errorf("access_expires_at = %s, want %s", tr.AccessExpiresAt, t0.Add(time.Hour))
	}
	if tr.User.Email != "ana@example.com" || tr.User.ID == "" || !tr.User.CreatedAt.Equal(t0) {
		t.Errorf("user = %+v", tr.User)
	}
	// The store holds hashes only.
	h := sha256.Sum256([]byte(tr.AccessToken))
	if _, err := e.st.Authenticate(context.Background(), h[:], t0); err != nil {
		t.Errorf("access token hash is not SHA-256 of the token: %v", err)
	}
}

func TestTokenExchangeCreatesTheUserOnce(t *testing.T) {
	e := newEnv(t)
	a := e.signIn("a@example.com", "phone")
	b := e.signIn("A@example.com", "tablet")
	if a.User.ID != b.User.ID {
		t.Errorf("two users for one address: %q %q", a.User.ID, b.User.ID)
	}
	if users, _, sessions, _ := e.st.Counts(); users != 1 || sessions != 2 {
		t.Errorf("users = %d sessions = %d, want 1 and 2", users, sessions)
	}
	if a.AccessToken == b.AccessToken || a.RefreshToken == b.RefreshToken {
		t.Error("two sessions share a token")
	}
}

func TestTokenExchangeErrors(t *testing.T) {
	t.Run("no code requested", func(t *testing.T) {
		e := newEnv(t)
		e.wantError(e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": "123456"}, nil), 400, "invalid_code")
	})
	t.Run("wrong code", func(t *testing.T) {
		e := newEnv(t)
		e.requestCode("a@example.com")
		code := e.mail.lastCode(t)
		wrong := "000000"
		if code == wrong {
			wrong = "000001"
		}
		e.wantError(e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": wrong}, nil), 400, "invalid_code")
		if _, _, sessions, _ := e.st.Counts(); sessions != 0 {
			t.Error("a session was opened")
		}
	})
	t.Run("expired", func(t *testing.T) {
		e := newEnv(t)
		e.requestCode("a@example.com")
		code := e.mail.lastCode(t)
		e.clock.advance(10 * time.Minute)
		e.wantError(e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": code}, nil), 400, "code_expired")
	})
	t.Run("a used code cannot be used again", func(t *testing.T) {
		e := newEnv(t)
		e.signIn("a@example.com", "d")
		code := e.mail.lastCode(t)
		e.wantError(e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": code}, nil), 400, "invalid_code")
	})
	t.Run("five wrong attempts burn the code", func(t *testing.T) {
		e := newEnv(t)
		e.requestCode("a@example.com")
		code := e.mail.lastCode(t)
		wrong := "000000"
		if code == wrong {
			wrong = "000001"
		}
		try := func(c string) *httptest.ResponseRecorder {
			return e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": c}, nil)
		}
		for i := 1; i <= 4; i++ {
			e.wantError(try(wrong), 400, "invalid_code")
		}
		e.wantError(try(wrong), 429, "too_many_attempts")
		e.wantError(try(code), 429, "too_many_attempts") // burned: even the right one
		e.requestCode("a@example.com")
		if rec := try(e.mail.lastCode(t)); rec.Code != 200 {
			t.Errorf("fresh code after a burn = %d", rec.Code)
		}
	})
	t.Run("malformed input is rejected without burning attempts", func(t *testing.T) {
		e := newEnv(t)
		e.requestCode("a@example.com")
		code := e.mail.lastCode(t)
		bad := []any{
			"{nope", nil, map[string]string{},
			map[string]string{"email": "a@example.com"},
			map[string]string{"code": code},
			map[string]string{"email": "nope", "code": code},
			map[string]string{"email": "a@example.com", "code": "12345"},
			map[string]string{"email": "a@example.com", "code": "1234567"},
			map[string]string{"email": "a@example.com", "code": "abcdef"},
			map[string]string{"email": "a@example.com", "code": code, "device_name": strings.Repeat("x", 65)},
		}
		for i, b := range bad {
			for n := 0; n < 3; n++ { // would burn the code if they counted
				e.wantError(e.call("POST", "/v1/auth/token", b, nil), 400, "invalid_request")
			}
			_ = i
		}
		if rec := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": code, "device_name": strings.Repeat("ñ", 64)}, nil); rec.Code != 200 {
			t.Errorf("valid exchange after malformed ones = %d %s (64 characters are allowed)", rec.Code, rec.Body)
		}
	})
}

// ---- POST /v1/auth/refresh ----

func (e *env) refresh(tok string) *httptest.ResponseRecorder {
	return e.call("POST", "/v1/auth/refresh", map[string]string{"refresh_token": tok}, nil)
}

func TestRefreshRotatesTheTokens(t *testing.T) {
	e := newEnv(t)
	first := e.signIn("a@example.com", "d")
	e.clock.advance(30 * time.Minute)
	rec := e.refresh(first.RefreshToken)
	if rec.Code != 200 {
		t.Fatalf("status = %d %s", rec.Code, rec.Body)
	}
	second := decode[tokenResp](t, rec)
	if second.AccessToken == first.AccessToken || second.RefreshToken == first.RefreshToken ||
		second.User.ID != first.User.ID || second.User.Email != "a@example.com" {
		t.Errorf("rotation = %+v", second)
	}
	if !second.AccessExpiresAt.Equal(t0.Add(90 * time.Minute)) {
		t.Errorf("access_expires_at = %s", second.AccessExpiresAt)
	}
	e.wantError(e.call("GET", "/v1/account", nil, bearer(first.AccessToken)), 401, "unauthorized")
	if rec := e.call("GET", "/v1/account", nil, bearer(second.AccessToken)); rec.Code != 200 {
		t.Errorf("new access token = %d", rec.Code)
	}
	e.wantError(e.refresh(first.RefreshToken), 401, "invalid_refresh_token")
}

func TestRefreshReuseRevokesTheSession(t *testing.T) {
	e := newEnv(t)
	other := e.signIn("a@example.com", "other device")
	first := e.signIn("a@example.com", "stolen")
	second := decode[tokenResp](t, e.refresh(first.RefreshToken))
	// The old token shows up again after the 30 s grace window: someone
	// kept a copy.
	e.clock.advance(31 * time.Second)
	e.wantError(e.refresh(first.RefreshToken), 401, "invalid_refresh_token")
	e.wantError(e.call("GET", "/v1/account", nil, bearer(second.AccessToken)), 401, "unauthorized")
	e.wantError(e.refresh(second.RefreshToken), 401, "invalid_refresh_token")
	if rec := e.call("GET", "/v1/account", nil, bearer(other.AccessToken)); rec.Code != 200 {
		t.Errorf("another device was signed out: %d", rec.Code)
	}
}

// A retry of the last rotation within the grace window (a lost response) is
// refused without signing the device out.
func TestRefreshRetryWithinGraceKeepsTheSession(t *testing.T) {
	e := newEnv(t)
	first := e.signIn("a@example.com", "phone")
	second := decode[tokenResp](t, e.refresh(first.RefreshToken))
	e.clock.advance(10 * time.Second)
	e.wantError(e.refresh(first.RefreshToken), 401, "invalid_refresh_token")
	if rec := e.call("GET", "/v1/account", nil, bearer(second.AccessToken)); rec.Code != 200 {
		t.Errorf("retry within grace revoked the session: %d", rec.Code)
	}
	if rec := e.refresh(second.RefreshToken); rec.Code != 200 {
		t.Errorf("current refresh token stopped working: %d", rec.Code)
	}
}

func TestRefreshRejections(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("a@example.com", "d")
	e.wantError(e.refresh("not-a-token"), 401, "invalid_refresh_token")
	e.wantError(e.refresh(tr.AccessToken), 401, "invalid_refresh_token") // the wrong kind of token
	e.wantError(e.call("POST", "/v1/auth/refresh", map[string]string{}, nil), 400, "invalid_request")
	e.wantError(e.call("POST", "/v1/auth/refresh", "{nope", nil), 400, "invalid_request")
	e.clock.advance(90 * 24 * time.Hour)
	e.wantError(e.refresh(tr.RefreshToken), 401, "invalid_refresh_token")
}

// ---- logout and the bearer guard ----

func TestLogoutRevokesOnlyThisSession(t *testing.T) {
	e := newEnv(t)
	one := e.signIn("a@example.com", "one")
	two := e.signIn("a@example.com", "two")
	rec := e.call("POST", "/v1/auth/logout", nil, bearer(one.AccessToken))
	if rec.Code != 204 || rec.Body.Len() != 0 {
		t.Fatalf("status = %d %q", rec.Code, rec.Body)
	}
	e.wantError(e.call("GET", "/v1/account", nil, bearer(one.AccessToken)), 401, "unauthorized")
	e.wantError(e.refresh(one.RefreshToken), 401, "invalid_refresh_token")
	if rec := e.call("GET", "/v1/account", nil, bearer(two.AccessToken)); rec.Code != 200 {
		t.Errorf("other session = %d", rec.Code)
	}
}

func TestBearerGuard(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("a@example.com", "d")
	bad := map[string]map[string]string{
		"missing":        nil,
		"empty bearer":   {"Authorization": "Bearer "},
		"only the word":  {"Authorization": "Bearer"},
		"basic scheme":   {"Authorization": "Basic " + tr.AccessToken},
		"bare token":     {"Authorization": tr.AccessToken},
		"unknown token":  bearer("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"),
		"refresh token":  bearer(tr.RefreshToken),
		"app token only": {"X-App-Token": "x"},
	}
	for name, hdr := range bad {
		for _, route := range [][2]string{{"GET", "/v1/account"}, {"DELETE", "/v1/account"}, {"POST", "/v1/auth/logout"}} {
			t.Run(name+" "+route[0]+" "+route[1], func(t *testing.T) {
				e.wantError(e.call(route[0], route[1], nil, hdr), 401, "unauthorized")
			})
		}
	}
	if users, _, sessions, _ := e.st.Counts(); users != 1 || sessions != 1 {
		t.Errorf("a rejected request changed data: users %d sessions %d", users, sessions)
	}
	two := httptest.NewRequest("GET", "/v1/account", nil)
	two.Header.Add("Authorization", "Bearer "+tr.AccessToken)
	two.Header.Add("Authorization", "Bearer "+tr.AccessToken)
	rec := httptest.NewRecorder()
	e.h.ServeHTTP(rec, two)
	e.wantError(rec, 401, "unauthorized")

	if rec := e.call("GET", "/v1/account", nil, map[string]string{"Authorization": "bearer " + tr.AccessToken}); rec.Code != 200 {
		t.Errorf("lower-case scheme = %d, want 200 (RFC 9110: case-insensitive)", rec.Code)
	}
	e.clock.advance(time.Hour) // the access token lasts exactly 1 hour
	e.wantError(e.call("GET", "/v1/account", nil, bearer(tr.AccessToken)), 401, "unauthorized")
}

// ---- /v1/account ----

func TestGetAccount(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("Ana@Example.com", "d")
	rec := e.call("GET", "/v1/account", nil, bearer(tr.AccessToken))
	if rec.Code != 200 {
		t.Fatalf("status = %d", rec.Code)
	}
	acc := decode[struct {
		ID, Email string
		CreatedAt time.Time `json:"created_at"`
	}](t, rec)
	if acc.ID != tr.User.ID || acc.Email != "ana@example.com" || !acc.CreatedAt.Equal(t0) {
		t.Errorf("account = %+v", acc)
	}
}

func TestDeleteAccountDeletesEverything(t *testing.T) {
	e := newEnv(t)
	a1 := e.signIn("a@example.com", "one")
	a2 := e.signIn("a@example.com", "two")
	b := e.signIn("b@example.com", "bee")
	e.requestCode("a@example.com") // a pending code
	pending := e.mail.lastCode(t)

	rec := e.call("DELETE", "/v1/account", nil, bearer(a1.AccessToken))
	if rec.Code != 204 || rec.Body.Len() != 0 {
		t.Fatalf("status = %d %q", rec.Code, rec.Body)
	}
	if users, codes, sessions, refresh := e.st.Counts(); users != 1 || sessions != 1 || refresh != 1 || codes != 1 {
		t.Errorf("left: users %d codes %d sessions %d refresh %d; want only b's (1,1,1,1)", users, codes, sessions, refresh)
	}
	for _, tok := range []string{a1.AccessToken, a2.AccessToken} {
		e.wantError(e.call("GET", "/v1/account", nil, bearer(tok)), 401, "unauthorized")
	}
	for _, tok := range []string{a1.RefreshToken, a2.RefreshToken} {
		e.wantError(e.refresh(tok), 401, "invalid_refresh_token")
	}
	e.wantError(e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": pending}, nil), 400, "invalid_code")
	e.wantError(e.call("DELETE", "/v1/account", nil, bearer(a1.AccessToken)), 401, "unauthorized")
	if rec := e.call("GET", "/v1/account", nil, bearer(b.AccessToken)); rec.Code != 200 {
		t.Errorf("another user was affected: %d", rec.Code)
	}
	// Signing in again makes a brand-new account.
	if again := e.signIn("a@example.com", "new"); again.User.ID == a1.User.ID {
		t.Error("the deleted account came back with its old id")
	}
}

// ---- app token, availability ----

var accountRoutes = [][2]string{
	{"POST", "/v1/auth/code"}, {"POST", "/v1/auth/token"}, {"POST", "/v1/auth/refresh"},
	{"POST", "/v1/auth/logout"}, {"GET", "/v1/account"}, {"DELETE", "/v1/account"},
}

func TestAppTokenStillRequiredOnAccountRoutes(t *testing.T) {
	e := newEnv(t, httpapi.WithAppToken(testToken))
	for _, r := range accountRoutes {
		t.Run(r[0]+" "+r[1], func(t *testing.T) {
			rec := e.call(r[0], r[1], map[string]string{"email": "a@example.com"}, nil)
			e.wantError(rec, 401, "unauthorized")
			if m := decodeMessage(t, rec); m != "missing or invalid app token" {
				t.Errorf("message = %q", m)
			}
			e.wantError(e.call(r[0], r[1], nil, map[string]string{"X-App-Token": "wrong"}), 401, "unauthorized")
		})
	}
	if e.mail.count() != 0 {
		t.Error("a request without the app token reached the handler")
	}
	// With the token the flow works end to end; the bearer is separate.
	app := map[string]string{"X-App-Token": testToken}
	if rec := e.call("POST", "/v1/auth/code", map[string]string{"email": "a@example.com"}, app); rec.Code != 202 {
		t.Fatalf("code with app token = %d", rec.Code)
	}
	tok := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": e.mail.lastCode(t)}, app)
	tr := decode[tokenResp](t, tok)
	e.wantError(e.call("GET", "/v1/account", nil, bearer(tr.AccessToken)), 401, "unauthorized") // bearer alone is not enough
	if rec := e.call("GET", "/v1/account", nil, map[string]string{"X-App-Token": testToken, "Authorization": "Bearer " + tr.AccessToken}); rec.Code != 200 {
		t.Errorf("both credentials = %d", rec.Code)
	}
}

func decodeMessage(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	return decode[struct{ Error struct{ Message string } }](t, rec).Error.Message
}

func TestWithoutDatabaseAccountsAre503AndSearchWorks(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithMailer(&fakeMailer{}))
	for _, r := range accountRoutes {
		t.Run(r[0]+" "+r[1], func(t *testing.T) {
			req := httptest.NewRequest(r[0], r[1], strings.NewReader(`{"email":"a@example.com"}`))
			rec := httptest.NewRecorder()
			h.ServeHTTP(rec, req)
			if rec.Code != 503 || errorCode(t, rec) != "accounts_unavailable" {
				t.Errorf("status = %d %s", rec.Code, rec.Body)
			}
		})
	}
	if rec := do(h, "/v1/search/podcasts?q=x", ""); rec.Code != 200 {
		t.Errorf("search = %d, want 200", rec.Code)
	}
	if rec := do(h, "/health", ""); rec.Code != 200 {
		t.Errorf("health = %d, want 200", rec.Code)
	}
}

func TestStoreFailureIs500WithoutDetails(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("a@example.com", "d")
	boom := errors.New("boom: password=hunter2 host=db.internal")
	steps := map[string]func() *httptest.ResponseRecorder{
		"code": func() *httptest.ResponseRecorder { return e.requestCode("b@example.com") },
		"token": func() *httptest.ResponseRecorder {
			return e.call("POST", "/v1/auth/token", map[string]string{"email": "b@example.com", "code": "123456"}, nil)
		},
		"refresh": func() *httptest.ResponseRecorder { return e.refresh(tr.RefreshToken) },
		"bearer":  func() *httptest.ResponseRecorder { return e.call("GET", "/v1/account", nil, bearer(tr.AccessToken)) },
	}
	for name, step := range steps {
		t.Run(name, func(t *testing.T) {
			e.st.FailNext(boom)
			rec := step()
			e.wantError(rec, 500, "internal_error")
			if strings.Contains(rec.Body.String(), "hunter2") || strings.Contains(e.logs.String(), "hunter2") {
				t.Error("the store error text leaked")
			}
		})
	}
}

// ---- logging ----

func TestSecretsNeverLogged(t *testing.T) {
	const email = "secret.person@example.com"
	e := newEnv(t, httpapi.WithAppToken(testToken))
	app := map[string]string{"X-App-Token": testToken}
	e.call("POST", "/v1/auth/code", map[string]string{"email": email, "locale": "es"}, app)
	code := e.mail.lastCode(t)
	wrong := "000000"
	if code == wrong {
		wrong = "000001"
	}
	e.call("POST", "/v1/auth/token", map[string]string{"email": email, "code": wrong}, app)
	tr := decode[tokenResp](t, e.call("POST", "/v1/auth/token", map[string]string{"email": email, "code": code, "device_name": "Secret Phone"}, app))
	auth := map[string]string{"X-App-Token": testToken, "Authorization": "Bearer " + tr.AccessToken}
	e.call("GET", "/v1/account", nil, auth)
	rot := decode[tokenResp](t, e.call("POST", "/v1/auth/refresh", map[string]string{"refresh_token": tr.RefreshToken}, app))
	e.call("POST", "/v1/auth/refresh", map[string]string{"refresh_token": tr.RefreshToken}, app) // reuse
	e.call("POST", "/v1/auth/code", map[string]string{"email": "wrong-app-token@example.com"}, map[string]string{"X-App-Token": "bad-app-token"})
	e.call("GET", "/v1/account", nil, map[string]string{"X-App-Token": testToken, "Authorization": "Bearer not-valid-token-value"})
	e.mail.err = &mailer.Error{Kind: "status", Status: 500}
	e.call("POST", "/v1/auth/code", map[string]string{"email": email}, app)
	failedCode := e.mail.lastCode(t)
	e.st.FailNext(errors.New("db failure mentioning " + email))
	e.call("DELETE", "/v1/account", nil, map[string]string{"X-App-Token": testToken, "Authorization": "Bearer " + rot.AccessToken})
	e.call("DELETE", "/v1/account", nil, map[string]string{"X-App-Token": testToken, "Authorization": "Bearer " + rot.AccessToken})

	logs := e.logs.String()
	if logs == "" {
		t.Fatal("expected some log output to inspect")
	}
	for name, secret := range map[string]string{
		"email": email, "email local part": "secret.person", "code": code, "wrong code": wrong, "failed code": failedCode,
		"access token": tr.AccessToken, "refresh token": tr.RefreshToken, "rotated access": rot.AccessToken,
		"rotated refresh": rot.RefreshToken, "app token": testToken, "device name": "Secret Phone",
		"user id": tr.User.ID, "bearer": "Bearer ", "other email": "wrong-app-token@example.com",
	} {
		if strings.Contains(logs, secret) {
			t.Errorf("logs contain the %s (%q):\n%s", name, secret, logs)
		}
	}
}

func TestSensitiveResponsesAreNoStore(t *testing.T) {
	e := newEnv(t)
	e.requestCode("a@example.com")
	tok := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": e.mail.lastCode(t)}, nil)
	tr := decode[tokenResp](t, tok)
	rot := e.refresh(tr.RefreshToken)
	acc := e.call("GET", "/v1/account", nil, bearer(decode[tokenResp](t, rot).AccessToken))
	for name, rec := range map[string]*httptest.ResponseRecorder{"token": tok, "refresh": rot, "account": acc} {
		if rec.Code != 200 || rec.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("%s: status %d, Cache-Control %q; want 200 and no-store", name, rec.Code, rec.Header().Get("Cache-Control"))
		}
	}
}

func TestAppTokenFailuresAreRateLimitedOnAccountRoutes(t *testing.T) {
	e := newEnv(t, httpapi.WithAppToken(testToken), httpapi.WithRateLimit(2, time.Minute))
	for _, r := range accountRoutes {
		e = newEnv(t, httpapi.WithAppToken(testToken), httpapi.WithRateLimit(2, time.Minute))
		for i := 0; i < 2; i++ {
			e.wantError(e.call(r[0], r[1], nil, nil), 401, "unauthorized")
		}
		rec := e.call(r[0], r[1], nil, nil)
		e.wantError(rec, 429, "rate_limited")
		if rec.Header().Get("Retry-After") == "" {
			t.Errorf("%s %s: missing Retry-After", r[0], r[1])
		}
	}
}

// ---- the login email budget (S9, S10 of odd/tasks/launch-fixes.md) ----

// S10: 10 codes per address per day on top of 5 per hour; the 11th answers
// exactly like the hourly limit, for any address.
func TestCodeRequestPerEmailDailyLimit(t *testing.T) {
	e := newEnv(t, httpapi.WithCodeRateLimits(5, 1000, time.Hour))
	for i := 0; i < 10; i++ { // 61 minutes apart: the hourly limit never applies
		if rec := e.requestCode("a@example.com"); rec.Code != 202 {
			t.Fatalf("request %d = %d %s", i+1, rec.Code, rec.Body)
		}
		e.clock.advance(61 * time.Minute)
	}
	hourly := newEnv(t, httpapi.WithCodeRateLimits(1, 1000, time.Hour))
	hourly.requestCode("z@example.com")
	want := hourly.requestCode("z@example.com") // what the hourly limit answers
	rec := e.requestCode("A@Example.com")
	e.wantError(rec, 429, "rate_limited")
	if rec.Body.String() != want.Body.String() || rec.Header().Get("Content-Type") != want.Header().Get("Content-Type") || rec.Header().Get("Cache-Control") != want.Header().Get("Cache-Control") {
		t.Errorf("daily refusal differs from the hourly one: %q %v / %q %v", rec.Body, rec.Header(), want.Body, want.Header())
	}
	// The oldest code is 610 minutes old: it leaves the 24 h window in 830 minutes.
	if got := rec.Header().Get("Retry-After"); got != "49800" {
		t.Errorf("Retry-After = %q, want 49800", got)
	}
	if e.mail.count() != 10 {
		t.Errorf("mails = %d, want 10 (the refused request sends nothing)", e.mail.count())
	}
	if rec := e.requestCode("never-seen@example.com"); rec.Code != 202 {
		t.Errorf("another address = %d, want 202", rec.Code)
	}
	e.clock.advance(14 * time.Hour) // 24 h after the first code
	if rec := e.requestCode("a@example.com"); rec.Code != 202 {
		t.Errorf("after the oldest code left the window = %d, want 202", rec.Code)
	}
}

func setLoginMailCap(t *testing.T, e *env, n int) {
	t.Helper()
	if err := e.st.SetLoginMailDailyCap(context.Background(), n, t0); err != nil {
		t.Fatal(err)
	}
}

// S9: over the global cap the answer is 429 login_mail_limit with Retry-After
// the seconds to the next UTC midnight; nothing is reserved or sent.
func TestCodeRequestOverTheGlobalCapIs429WithItsOwnCode(t *testing.T) {
	e := newEnv(t)
	setLoginMailCap(t, e, 2)
	for _, a := range []string{"a@example.com", "b@example.com"} {
		if rec := e.requestCode(a); rec.Code != 202 {
			t.Fatalf("%s = %d", a, rec.Code)
		}
	}
	_, codesBefore, _, _ := e.st.Counts()
	rec := e.requestCode("c@example.com")
	e.wantError(rec, 429, "login_mail_limit")
	if got := rec.Header().Get("Retry-After"); got != "43200" { // t0 is 12:00 UTC
		t.Errorf("Retry-After = %q, want 43200", got)
	}
	if e.mail.count() != 2 {
		t.Errorf("mails = %d, want 2", e.mail.count())
	}
	if _, codesAfter, _, _ := e.st.Counts(); codesAfter != codesBefore {
		t.Errorf("a refused request reserved a code: %d -> %d", codesBefore, codesAfter)
	}
	// An address that already has a code is refused too, and keeps its code.
	e.wantError(e.requestCode("a@example.com"), 429, "login_mail_limit")
	if rec := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": sixDigits.FindString(e.mail.sent[0].Text)}, nil); rec.Code != 200 {
		t.Errorf("the code of a refused request's address no longer works: %d %s", rec.Code, rec.Body)
	}
	e.clock.advance(12*time.Hour - time.Second) // 23:59:59
	rec = e.requestCode("c@example.com")
	e.wantError(rec, 429, "login_mail_limit")
	if got := rec.Header().Get("Retry-After"); got != "1" {
		t.Errorf("Retry-After at 23:59:59 = %q, want 1", got)
	}
	e.clock.advance(time.Second) // UTC midnight: a new day
	if rec := e.requestCode("c@example.com"); rec.Code != 202 {
		t.Errorf("at UTC midnight = %d %s, want 202", rec.Code, rec.Body)
	}
}

func TestTheGlobalCapComesAfterTheIPLimitAndTheValidation(t *testing.T) {
	e := newEnv(t, httpapi.WithCodeRateLimits(5, 1, time.Hour))
	setLoginMailCap(t, e, 1)
	if rec := e.requestCode("a@example.com"); rec.Code != 202 {
		t.Fatalf("first = %d", rec.Code)
	}
	// The IP budget (1) is spent and the global cap too: the per-IP answer wins.
	e.wantError(e.requestCode("b@example.com"), 429, "rate_limited")

	e = newEnv(t)
	setLoginMailCap(t, e, 1)
	e.requestCode("a@example.com")
	e.wantError(e.requestCode("not an address"), 400, "invalid_request") // validation before the budget
	e.wantError(e.call("POST", "/v1/auth/code", "{", nil), 400, "invalid_request")

	// The per-address limit answers before the global cap: the same address
	// gets the same 429 whether or not the global budget is spent.
	e = newEnv(t, httpapi.WithCodeRateLimits(1, 1000, time.Hour))
	setLoginMailCap(t, e, 1)
	e.requestCode("a@example.com")
	e.wantError(e.requestCode("a@example.com"), 429, "rate_limited")
	e.wantError(e.requestCode("b@example.com"), 429, "login_mail_limit")
}

func TestAMissingMailerIs503EvenWhenTheGlobalCapIsSpent(t *testing.T) {
	st := storetest.NewFake()
	st.SetLoginMailDailyCap(context.Background(), 1, t0)
	h := httpapi.NewHandler(httpapi.WithStore(st), httpapi.WithClock(func() time.Time { return t0 }))
	for i := 0; i < 2; i++ {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest("POST", "/v1/auth/code", strings.NewReader(`{"email":"a@example.com"}`)))
		if rec.Code != 503 {
			t.Fatalf("status = %d, want 503 mail_unavailable", rec.Code)
		}
	}
}

// The review account sends no mail: it neither uses the budget nor is refused by it.
func TestTheReviewAccountDoesNotUseTheLoginMailBudget(t *testing.T) {
	review, err := httpapi.ReviewAccount("review@example.com", "123456")
	if err != nil {
		t.Fatal(err)
	}
	e := newEnv(t, review)
	setLoginMailCap(t, e, 1)
	if rec := e.requestCode("review@example.com"); rec.Code != 202 {
		t.Fatalf("review code = %d", rec.Code)
	}
	if rec := e.requestCode("a@example.com"); rec.Code != 202 {
		t.Fatalf("the review code used the budget: %d", rec.Code)
	}
	if rec := e.requestCode("review@example.com"); rec.Code != 202 { // cap spent now
		t.Errorf("the review account was refused by the global cap: %d %s", rec.Code, rec.Body)
	}
	if e.mail.count() != 1 {
		t.Errorf("mails = %d, want 1", e.mail.count())
	}
}

// A mail the provider refuses gives its slot back: an outage must not burn the
// day's budget.
func TestAFailedSendDoesNotSpendTheLoginMailBudget(t *testing.T) {
	e := newEnv(t)
	setLoginMailCap(t, e, 2)
	e.mail.err = errors.New("provider down")
	for i := 0; i < 5; i++ { // more failures than the cap
		e.wantError(e.requestCode("a@example.com"), 503, "mail_failed")
		e.clock.advance(time.Minute)
	}
	e.mail.err = nil
	for _, a := range []string{"b@example.com", "c@example.com"} {
		if rec := e.requestCode(a); rec.Code != 202 {
			t.Fatalf("%s after the outage = %d %s", a, rec.Code, rec.Body)
		}
	}
	e.wantError(e.requestCode("d@example.com"), 429, "login_mail_limit")
}

func TestLoginCodeCountersForTheDailyReport(t *testing.T) {
	stats := errsummary.New(func() time.Time { return t0 })
	review, _ := httpapi.ReviewAccount("review@example.com", "123456")
	e := newEnv(t, httpapi.WithStats(stats), httpapi.WithCodeRateLimits(1, 1000, time.Hour), review)
	setLoginMailCap(t, e, 2)
	e.requestCode("a@example.com")      // sent
	e.requestCode("a@example.com")      // refused by the address limit (hour)
	e.requestCode("review@example.com") // no mail: not sent
	e.requestCode("b@example.com")      // sent
	e.requestCode("c@example.com")      // refused by the global cap
	e.requestCode("c@example.com")      // refused by the global cap
	e.requestCode("nope")               // invalid: counted nowhere
	s := stats.SnapshotAndReset()
	if s.LoginCodesSent != 2 || s.LoginCodesRefusedAddress != 1 || s.LoginCodesRefusedGlobal != 2 {
		t.Errorf("sent %d, address %d, global %d; want 2, 1, 2", s.LoginCodesSent, s.LoginCodesRefusedAddress, s.LoginCodesRefusedGlobal)
	}
}

type recordingAlerter struct {
	mu            sync.Mutex
	sent, refused []time.Time
	figures       [][2]int // used, limit of each refusal
}

func (r *recordingAlerter) Sent(now time.Time) {
	r.mu.Lock()
	r.sent = append(r.sent, now)
	r.mu.Unlock()
}
func (r *recordingAlerter) Refused(now time.Time, used, limit int) {
	r.mu.Lock()
	r.refused = append(r.refused, now)
	r.figures = append(r.figures, [2]int{used, limit})
	r.mu.Unlock()
}

// The alert is told about each accepted mail and each refusal by the global
// cap, with the instant the request was evaluated at, and about nothing else.
func TestTheLoginMailAlertIsToldAboutSendsAndGlobalRefusals(t *testing.T) {
	al := &recordingAlerter{}
	e := newEnv(t, httpapi.WithLoginMailAlert(al), httpapi.WithCodeRateLimits(1, 1000, time.Hour))
	setLoginMailCap(t, e, 1)
	e.requestCode("a@example.com") // sent
	e.requestCode("a@example.com") // address limit: not told
	e.clock.advance(time.Minute)
	e.requestCode("b@example.com") // global cap: refused
	e.mail.err = errors.New("down")
	e.requestCode("x@example.com") // refused by the cap before any send
	if len(al.sent) != 1 || !al.sent[0].Equal(t0) {
		t.Errorf("sent = %v, want one at %v", al.sent, t0)
	}
	if len(al.figures) != 2 || al.figures[0] != [2]int{1, 1} {
		t.Errorf("figures = %v, want the store's 1 of 1 twice", al.figures)
	}
	if len(al.refused) != 2 || !al.refused[0].Equal(t0.Add(time.Minute)) {
		t.Errorf("refused = %v, want two, the first at %v", al.refused, t0.Add(time.Minute))
	}
}
