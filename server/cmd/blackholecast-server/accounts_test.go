package main

import (
	"bytes"
	"context"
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

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
	"blackholecast/server/internal/store/storetest"
)

func captureLogs(t *testing.T) *bytes.Buffer {
	t.Helper()
	var buf bytes.Buffer
	prev := slog.Default()
	slog.SetDefault(slog.New(slog.NewTextHandler(&buf, &slog.HandlerOptions{Level: slog.LevelDebug})))
	t.Cleanup(func() { slog.SetDefault(prev) })
	return &buf
}

func send(h http.Handler, method, path, body string, hdr map[string]string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func errCode(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	var b struct{ Error struct{ Code string } }
	if err := json.Unmarshal(rec.Body.Bytes(), &b); err != nil {
		t.Fatalf("not JSON: %q", rec.Body)
	}
	return b.Error.Code
}

type recordingMailer struct {
	mu   sync.Mutex
	msgs []mailer.Message
}

func (m *recordingMailer) Send(_ context.Context, msg mailer.Message) error {
	m.mu.Lock()
	m.msgs = append(m.msgs, msg)
	m.mu.Unlock()
	return nil
}

// stubMailer replaces the Resend constructor for one test and records what
// main passed to it.
func stubMailer(t *testing.T) (m *recordingMailer, gotKey, gotFrom *string) {
	t.Helper()
	m, gotKey, gotFrom = &recordingMailer{}, new(string), new(string)
	prev := newMailer
	newMailer = func(key, from string) mailer.Mailer { *gotKey, *gotFrom = key, from; return m }
	t.Cleanup(func() { newMailer = prev })
	return
}

func TestAccountsDisabledWithoutDatabaseURL(t *testing.T) {
	logs := captureLogs(t)
	env := map[string]string{"PODCASTINDEX_API_KEY": "fake-key", "PODCASTINDEX_API_SECRET": "fake-secret", "RESEND_API_KEY": "re_fake_test_value"}
	getenv := func(k string) string { return env[k] }
	st, closeStore, err := openStore(context.Background(), getenv)
	if err != nil || st != nil {
		t.Fatalf("openStore without DATABASE_URL = %v, %v; want nil store and no error", st, err)
	}
	closeStore()
	h := newHandler(getenv)
	for _, r := range [][2]string{{"POST", "/v1/auth/code"}, {"POST", "/v1/auth/token"}, {"POST", "/v1/auth/refresh"}, {"POST", "/v1/auth/logout"}, {"GET", "/v1/account"}, {"DELETE", "/v1/account"}} {
		rec := send(h, r[0], r[1], `{"email":"a@example.com"}`, nil)
		if rec.Code != 503 || errCode(t, rec) != "accounts_unavailable" {
			t.Errorf("%s %s = %d %s, want 503 accounts_unavailable", r[0], r[1], rec.Code, rec.Body)
		}
	}
	if rec := send(h, "GET", "/v1/search/podcasts?q=", "", nil); rec.Code != 400 { // search is wired
		t.Errorf("search = %d, want 400 (wired, bad query)", rec.Code)
	}
	if rec := send(h, "GET", "/health", "", nil); rec.Code != 200 {
		t.Errorf("health = %d", rec.Code)
	}
	if !strings.Contains(logs.String(), "DATABASE_URL") {
		t.Errorf("no startup warning about DATABASE_URL: %q", logs)
	}
	if strings.Contains(logs.String(), "re_fake_test_value") {
		t.Error("logs contain the mail API key")
	}
}

func TestMailDisabledWithoutResendKey(t *testing.T) {
	logs := captureLogs(t)
	h := newHandler(func(string) string { return "" }, httpapi.WithStore(storetest.NewFake()))
	rec := send(h, "POST", "/v1/auth/code", `{"email":"a@example.com"}`, nil)
	if rec.Code != 503 || errCode(t, rec) != "mail_unavailable" {
		t.Errorf("code request = %d %s, want 503 mail_unavailable", rec.Code, rec.Body)
	}
	if !strings.Contains(logs.String(), "RESEND_API_KEY") {
		t.Errorf("no startup warning about RESEND_API_KEY: %q", logs)
	}
}

func TestMailerConfigFromEnv(t *testing.T) {
	logs := captureLogs(t)
	const key = "re_fake_test_value"
	for name, tc := range map[string]struct {
		env      map[string]string
		wantFrom string
	}{
		"default sender": {map[string]string{"RESEND_API_KEY": key}, "BlackholeCast <login@blackholecast.com>"},
		"MAIL_FROM":      {map[string]string{"RESEND_API_KEY": key, "MAIL_FROM": "Me <me@example.org>"}, "Me <me@example.org>"},
		// Values pasted with surrounding spaces or a newline still work.
		"trimmed": {map[string]string{"RESEND_API_KEY": "  " + key + "\n", "MAIL_FROM": " Me <me@example.org>\n"}, "Me <me@example.org>"},
	} {
		t.Run(name, func(t *testing.T) {
			m, gotKey, gotFrom := stubMailer(t)
			h := newHandler(func(k string) string { return tc.env[k] }, httpapi.WithStore(storetest.NewFake()))
			if rec := send(h, "POST", "/v1/auth/code", `{"email":"a@example.com"}`, nil); rec.Code != 202 {
				t.Fatalf("code request = %d %s", rec.Code, rec.Body)
			}
			if *gotKey != key || *gotFrom != tc.wantFrom {
				t.Errorf("mailer built with key %q from %q", *gotKey, *gotFrom)
			}
			if len(m.msgs) != 1 {
				t.Errorf("messages = %d", len(m.msgs))
			}
		})
	}
	if strings.Contains(logs.String(), key) {
		t.Error("logs contain the mail API key")
	}
}

func TestOpenStoreErrorNeverLeaksTheURL(t *testing.T) {
	const pw = "s3cr3t-pw-for-test"
	_, _, err := openStore(context.Background(), func(k string) string {
		if k == "DATABASE_URL" {
			return "postgres://user:" + pw + "@host:notaport/db"
		}
		return ""
	})
	if err == nil || strings.Contains(err.Error(), pw) {
		t.Errorf("err = %v; want an error without the password", err)
	}
}

// End to end against a real Postgres (TEST_DATABASE_URL): start-up opens the
// store and migrates, then the whole account lifecycle runs.
func TestAccountLifecycleOnPostgres(t *testing.T) {
	url := pgtest.SchemaURL(t)
	m, _, _ := stubMailer(t)
	env := map[string]string{"DATABASE_URL": url, "RESEND_API_KEY": "re_fake_test_value", "BLACKHOLECAST_APP_TOKEN": "fake-app"}
	getenv := func(k string) string { return env[k] }
	st, closeStore, err := openStore(context.Background(), getenv)
	if err != nil || st == nil {
		t.Fatalf("openStore = %v, %v", st, err)
	}
	defer closeStore()
	h := newHandler(getenv, httpapi.WithStore(st))
	app := map[string]string{"X-App-Token": "fake-app"}

	if rec := send(h, "POST", "/v1/auth/code", `{"email":"Ana@Example.com","locale":"ca"}`, app); rec.Code != 202 {
		t.Fatalf("code = %d %s", rec.Code, rec.Body)
	}
	code := regexp.MustCompile(`\d{6}`).FindString(m.msgs[0].Text)
	rec := send(h, "POST", "/v1/auth/token", `{"email":"ana@example.com","code":"`+code+`","device_name":"phone"}`, app)
	if rec.Code != 200 {
		t.Fatalf("token = %d %s", rec.Code, rec.Body)
	}
	var tr struct {
		AccessToken  string `json:"access_token"`
		RefreshToken string `json:"refresh_token"`
	}
	json.Unmarshal(rec.Body.Bytes(), &tr)
	bearer := map[string]string{"X-App-Token": "fake-app", "Authorization": "Bearer " + tr.AccessToken}
	if rec := send(h, "GET", "/v1/account", "", bearer); rec.Code != 200 || !strings.Contains(rec.Body.String(), `"ana@example.com"`) {
		t.Fatalf("account = %d %s", rec.Code, rec.Body)
	}
	rec = send(h, "POST", "/v1/auth/refresh", `{"refresh_token":"`+tr.RefreshToken+`"}`, app)
	if rec.Code != 200 {
		t.Fatalf("refresh = %d %s", rec.Code, rec.Body)
	}
	json.Unmarshal(rec.Body.Bytes(), &tr)
	bearer["Authorization"] = "Bearer " + tr.AccessToken
	if rec := send(h, "DELETE", "/v1/account", "", bearer); rec.Code != 204 {
		t.Fatalf("delete = %d %s", rec.Code, rec.Body)
	}
	if rec := send(h, "GET", "/v1/account", "", bearer); rec.Code != 401 {
		t.Errorf("account after delete = %d, want 401", rec.Code)
	}
}

type countingPurger struct {
	mu      sync.Mutex
	cutoffs []time.Time
	err     error
}

func (p *countingPurger) PurgeLoginCodes(_ context.Context, before time.Time) (int64, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.cutoffs = append(p.cutoffs, before)
	return 0, p.err
}

func (p *countingPurger) calls() []time.Time {
	p.mu.Lock()
	defer p.mu.Unlock()
	return append([]time.Time(nil), p.cutoffs...)
}

func TestPurgeLoopRunsOnScheduleAndStopsOnShutdown(t *testing.T) {
	logs := captureLogs(t)
	p := &countingPurger{err: errors.New("db failure for secret.person@example.com")}
	base := time.Date(2026, 11, 20, 12, 0, 0, 0, time.UTC)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		purgeLoginCodes(ctx, p, 5*time.Millisecond, func() time.Time { return base })
		close(done)
	}()
	deadline := time.After(5 * time.Second)
	for len(p.calls()) < 3 { // keeps going after an error
		select {
		case <-deadline:
			t.Fatalf("only %d purges", len(p.calls()))
		case <-time.After(time.Millisecond):
		}
	}
	cancel()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the purge loop did not stop on shutdown")
	}
	for _, c := range p.calls() {
		if want := base.Add(-store.LoginCodeRetention); !c.Equal(want) {
			t.Fatalf("cutoff = %s, want %s (24 h retention)", c, want)
		}
	}
	if strings.Contains(logs.String(), "secret.person") {
		t.Error("the store error text was logged")
	}
	if !strings.Contains(logs.String(), "login code purge failed") {
		t.Errorf("failure not logged: %q", logs)
	}
}

func TestAppTokenWarningNamesAccountRoutes(t *testing.T) {
	logs := captureLogs(t)
	newHandler(func(string) string { return "" })
	if !strings.Contains(logs.String(), "account routes") {
		t.Errorf("startup warning does not mention the account routes: %q", logs)
	}
}

func TestEmptyAppTokenAlsoOpensAccountRoutes(t *testing.T) {
	captureLogs(t)
	h := newHandler(func(string) string { return "" }, httpapi.WithStore(storetest.NewFake()))
	if rec := send(h, "GET", "/v1/account", "", nil); rec.Code != 401 || errCode(t, rec) != "unauthorized" {
		t.Errorf("without app token and bearer = %d %s; want the bearer 401, not an app-token rejection", rec.Code, rec.Body)
	}
	if strings.Contains(send(h, "GET", "/v1/account", "", nil).Body.String(), "app token") {
		t.Error("the app token guard is active although BLACKHOLECAST_APP_TOKEN is empty")
	}
}

// A key that does not look like a Resend key is reported at start-up without
// its value (a wrong paste otherwise only shows up as failed sends).
func TestStartupWarnsAboutAnUnusualMailKey(t *testing.T) {
	logs := captureLogs(t)
	newHandler(func(k string) string {
		return map[string]string{"RESEND_API_KEY": `"re_quoted_value"`}[k]
	}, httpapi.WithStore(storetest.NewFake()))
	if !strings.Contains(logs.String(), "does not start with re_") {
		t.Errorf("no warning: %q", logs)
	}
	if strings.Contains(logs.String(), "re_quoted_value") {
		t.Error("the warning leaks the key")
	}
}

func TestReviewAccountFromEnv(t *testing.T) {
	const email, code = "review@example.com", "482913"
	t.Run("enabled", func(t *testing.T) {
		logs := captureLogs(t)
		m, _, _ := stubMailer(t)
		env := map[string]string{"RESEND_API_KEY": "re_fake_test_value", "BLACKHOLECAST_REVIEW_EMAIL": email, "BLACKHOLECAST_REVIEW_CODE": code}
		h := newHandler(func(k string) string { return env[k] }, httpapi.WithStore(storetest.NewFake()))
		if rec := send(h, "POST", "/v1/auth/code", `{"email":"review@example.com"}`, nil); rec.Code != 202 {
			t.Fatalf("code request = %d %s", rec.Code, rec.Body)
		}
		if len(m.msgs) != 0 {
			t.Errorf("emails sent to the review account = %d", len(m.msgs))
		}
		rec := send(h, "POST", "/v1/auth/token", `{"email":"review@example.com","code":"482913","device_name":"Pixel"}`, nil)
		if rec.Code != 200 {
			t.Fatalf("token exchange = %d %s", rec.Code, rec.Body)
		}
		if !strings.Contains(logs.String(), "review account enabled") {
			t.Errorf("no startup line about the review account: %q", logs)
		}
		if strings.Contains(logs.String(), email) || strings.Contains(logs.String(), code) {
			t.Errorf("logs contain the review email or code: %q", logs)
		}
	})
	for name, env := range map[string]map[string]string{
		"only the email": {"BLACKHOLECAST_REVIEW_EMAIL": email},
		"only the code":  {"BLACKHOLECAST_REVIEW_CODE": code},
		"invalid code":   {"BLACKHOLECAST_REVIEW_EMAIL": email, "BLACKHOLECAST_REVIEW_CODE": "12345"},
		"blank email":    {"BLACKHOLECAST_REVIEW_EMAIL": " \n", "BLACKHOLECAST_REVIEW_CODE": code},
		"blank code":     {"BLACKHOLECAST_REVIEW_EMAIL": email, "BLACKHOLECAST_REVIEW_CODE": " "},
		"only blanks":    {"BLACKHOLECAST_REVIEW_EMAIL": " ", "BLACKHOLECAST_REVIEW_CODE": "\n"},
	} {
		t.Run(name, func(t *testing.T) {
			logs := captureLogs(t)
			m, _, _ := stubMailer(t)
			env["RESEND_API_KEY"] = "re_fake_test_value"
			h := newHandler(func(k string) string { return env[k] }, httpapi.WithStore(storetest.NewFake()))
			if rec := send(h, "POST", "/v1/auth/code", `{"email":"review@example.com"}`, nil); rec.Code != 202 {
				t.Fatalf("code request = %d %s", rec.Code, rec.Body)
			}
			if len(m.msgs) != 1 {
				t.Errorf("emails sent = %d, want 1: the address is an ordinary account", len(m.msgs))
			}
			if !strings.Contains(logs.String(), "review account disabled") {
				t.Errorf("no startup warning: %q", logs)
			}
			if strings.Contains(logs.String(), email) || strings.Contains(logs.String(), code) {
				t.Errorf("logs contain the review email or code: %q", logs)
			}
		})
	}
	t.Run("not configured is silent", func(t *testing.T) {
		logs := captureLogs(t)
		stubMailer(t)
		newHandler(func(k string) string { return map[string]string{"RESEND_API_KEY": "re_fake_test_value"}[k] }, httpapi.WithStore(storetest.NewFake()))
		if strings.Contains(logs.String(), "review account") {
			t.Errorf("review account mentioned without its settings: %q", logs)
		}
	})
}
