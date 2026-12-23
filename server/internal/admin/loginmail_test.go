package admin_test

import (
	"bytes"
	"context"
	"log/slog"
	"net/url"
	"regexp"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/access/accesstest"
	"blackholecast/server/internal/admin"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
	"blackholecast/server/internal/store/storetest"
)

// The global daily cap on login code emails (S9 of odd/tasks/launch-fixes.md):
// the login mail page shows today's count and the cap and sets the cap.

type annAndLoginMail interface {
	store.AnnouncementStore
	store.LoginMailStore
	store.Store
}

type loginMailSite struct {
	*site
	lm store.LoginMailStore
	st annAndLoginMail
}

func newLoginMailSite(t *testing.T, st annAndLoginMail) *loginMailSite {
	t.Helper()
	m := &loginMailSite{site: &site{t: t, st: st, issuer: accesstest.New(t), logs: &bytes.Buffer{}}, lm: st, st: st}
	h, err := admin.New(admin.Config{
		Host: host, Verifier: m.issuer.Verifier(t, "maintainer@example.com"), Store: st, LoginMail: st,
		Now: func() time.Time { return now }, Logger: slog.New(slog.NewTextHandler(m.logs, nil)),
	})
	if err != nil {
		t.Fatal(err)
	}
	m.h = h
	return m
}

func loginMailBackends(t *testing.T, f func(t *testing.T, st annAndLoginMail)) {
	t.Run("fake", func(t *testing.T) { f(t, storetest.NewFake()) })
	t.Run("postgres", func(t *testing.T) {
		u := pgtest.SchemaURL(t)
		p, err := store.Open(context.Background(), u)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(p.Close)
		pgtest.EmptyAnnouncements(t, u)
		f(t, p)
	})
}

func (m *loginMailSite) cap() int {
	m.t.Helper()
	n, err := m.lm.LoginMailDailyCap(context.Background())
	if err != nil {
		m.t.Fatal(err)
	}
	return n
}

func (m *loginMailSite) setCap(csrf string, form url.Values) (status int, location string, body string) {
	m.t.Helper()
	form.Set("csrf", csrf)
	rec := m.do(req{method: "POST", path: "/login-mail/cap", form: form})
	return rec.Code, rec.Header().Get("Location"), rec.Body.String()
}

var mailTodayLine = regexp.MustCompile(`Login code emails today \(UTC\): (\d+) of (\d+)`)

func TestLoginMailPageShowsTodaysCountAndTheCap(t *testing.T) {
	loginMailBackends(t, func(t *testing.T, st annAndLoginMail) {
		m := newLoginMailSite(t, st)
		reserve := func(email string, at time.Time, noMail bool) {
			t.Helper()
			c := store.NewLoginCode{Email: email, Salt: []byte("s"), Hash: []byte("h"), Now: at, Expires: at.Add(10 * time.Minute), NoMail: noMail}
			if _, err := st.ReserveLoginCode(context.Background(), c, store.RateLimit{Max: 100, Window: time.Hour}); err != nil {
				t.Fatal(err)
			}
		}
		reserve("a@example.com", now, false)
		reserve("b@example.com", now.Add(-time.Minute), false)
		reserve("review@example.com", now, true)                  // sends no mail: not counted
		reserve("old@example.com", now.Add(-13*time.Hour), false) // the day before (UTC): not today's
		body := m.do(req{path: "/login-mail"}).Body.String()
		if got := mailTodayLine.FindStringSubmatch(body); got == nil || got[1] != "2" || got[2] != "80" {
			t.Errorf("count line = %v\n%s", got, body)
		}
		for _, want := range []string{`action="/login-mail/cap"`, `name="daily_cap"`, `value="80"`, `name="csrf"`, "the mail provider", "this cap protects that quota", "review account"} {
			if !strings.Contains(body, want) {
				t.Errorf("page lacks %s:\n%s", want, body)
			}
		}
		for _, addr := range []string{"a@example.com", "b@example.com", "old@example.com", "review@example.com"} {
			if strings.Contains(body, addr) { // nobody's address is on the page
				t.Errorf("the page shows %s:\n%s", addr, body)
			}
		}
	})
}

func TestSettingTheLoginMailCapAppliesAndIsAudited(t *testing.T) {
	loginMailBackends(t, func(t *testing.T, st annAndLoginMail) {
		m := newLoginMailSite(t, st)
		csrf := m.token("/login-mail")
		logged := m.logs.Len()
		status, loc, _ := m.setCap(csrf, url.Values{"daily_cap": {" 60 "}})
		if status != 303 || loc != "/login-mail" {
			t.Fatalf("set: %d %q", status, loc)
		}
		if m.cap() != 60 {
			t.Errorf("stored cap = %d, want 60", m.cap())
		}
		line := m.logs.String()[logged:]
		if !strings.Contains(line, "login mail daily cap changed") || !strings.Contains(line, "old=80") || !strings.Contains(line, "new=60") ||
			!strings.Contains(line, "maintainer@example.com") {
			t.Errorf("audit line = %q", line)
		}
		if got := mailTodayLine.FindStringSubmatch(m.do(req{path: "/login-mail"}).Body.String()); got == nil || got[2] != "60" {
			t.Errorf("page after the change: %v", got)
		}
		for _, ok := range []string{"1", "100000"} { // the ends of the range
			if status, _, body := m.setCap(csrf, url.Values{"daily_cap": {ok}}); status != 303 {
				t.Errorf("%s: %d %s", ok, status, body)
			}
		}
	})
}

func TestSettingTheLoginMailCapRefusesBadValuesAndChangesNothing(t *testing.T) {
	loginMailBackends(t, func(t *testing.T, st annAndLoginMail) {
		m := newLoginMailSite(t, st)
		csrf := m.token("/login-mail")
		if status, _, _ := m.setCap(csrf, url.Values{"daily_cap": {"50"}}); status != 303 {
			t.Fatal(status)
		}
		logged := m.logs.Len()
		for name, form := range map[string]url.Values{
			"empty": {"daily_cap": {""}}, "missing": {}, "zero": {"daily_cap": {"0"}}, "negative": {"daily_cap": {"-5"}},
			"too big": {"daily_cap": {"100001"}}, "huge": {"daily_cap": {strings.Repeat("9", 40)}}, "text": {"daily_cap": {"12x"}},
			"decimal": {"daily_cap": {"1.5"}}, "exponent": {"daily_cap": {"1e3"}}, "plus": {"daily_cap": {"+5"}},
			"repeated": {"daily_cap": {"10", "20"}}, "non ascii": {"daily_cap": {"٣٠"}},
		} {
			status, _, body := m.setCap(csrf, form)
			if status != 422 || !strings.Contains(body, `role="alert"`) || !strings.Contains(body, "Nothing was changed") {
				t.Errorf("%s: %d\n%s", name, status, body)
			}
			if m.cap() != 50 {
				t.Errorf("%s: the cap is now %d", name, m.cap())
			}
		}
		if strings.Contains(m.logs.String()[logged:], "login mail daily cap changed") {
			t.Error("a refused change was logged as done")
		}
	})
}

func TestSettingTheLoginMailCapNeedsTheCSRFProof(t *testing.T) {
	m := newLoginMailSite(t, storetest.NewFake())
	for _, csrf := range []string{"", "deadbeef"} {
		if status, _, _ := m.setCap(csrf, url.Values{"daily_cap": {"5"}}); status != 403 {
			t.Errorf("csrf %q: %d, want 403", csrf, status)
		}
	}
	if m.cap() != 80 {
		t.Errorf("the cap changed without proof: %d", m.cap())
	}
	if rec := m.do(req{method: "POST", path: "/login-mail/cap", form: url.Values{"daily_cap": {"5"}}, noToken: true}); rec.Code != 403 {
		t.Errorf("without Access token: %d", rec.Code)
	}
}

func TestLoginMailPageIsOffWithoutItsStore(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	for _, p := range []string{"/login-mail"} {
		if rec := s.do(req{path: p}); rec.Code != 404 {
			t.Errorf("%s off: %d, want 404", p, rec.Code)
		}
	}
	if rec := s.do(req{method: "POST", path: "/login-mail/cap", form: url.Values{"daily_cap": {"5"}}}); rec.Code != 404 && rec.Code != 403 {
		t.Errorf("POST off: %d", rec.Code)
	}
}
