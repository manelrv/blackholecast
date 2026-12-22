package admin_test

import (
	"context"
	"net/url"
	"regexp"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

// The global daily cap on new share links (S5 of odd/tasks/launch-fixes.md):
// the shares page shows today's count and the cap and sets the cap.

func (m *shareSite) cap() int {
	m.t.Helper()
	n, err := m.sh.ShareDailyCap(context.Background())
	if err != nil {
		m.t.Fatal(err)
	}
	return n
}

func (m *shareSite) setCap(csrf string, form url.Values) (status int, location string, body string) {
	m.t.Helper()
	form.Set("csrf", csrf)
	rec := m.do(req{method: "POST", path: "/shares/cap", form: form})
	return rec.Code, rec.Header().Get("Location"), rec.Body.String()
}

var todayLine = regexp.MustCompile(`New share links today \(UTC\): (\d+) of (\d+)`)

func TestSharesPageShowsTodaysCountAndTheCap(t *testing.T) {
	shareBackends(t, func(t *testing.T, st annAndShares) {
		m := newShareSite(t, st)
		m.seed("abcdefgh2")
		m.seed("abcdefgh3")
		// Created the day before (UTC): not today's.
		old := store.Share{Code: "yesterday9", Kind: "radio", StationID: "curated:old", Title: "Old"}
		if _, _, err := st.UpsertShare(context.Background(), old, now.Add(-24*time.Hour)); err != nil {
			t.Fatal(err)
		}
		rec := m.do(req{path: "/shares"})
		body := rec.Body.String()
		if got := todayLine.FindStringSubmatch(body); got == nil || got[1] != "2" || got[2] != "1000" {
			t.Errorf("count line = %v\n%s", got, body)
		}
		for _, want := range []string{`action="/shares/cap"`, `name="daily_cap"`, `value="1000"`, `name="csrf"`} {
			if !strings.Contains(body, want) {
				t.Errorf("page lacks %s:\n%s", want, body)
			}
		}
	})
}

func TestSettingTheCapAppliesAndIsAudited(t *testing.T) {
	shareBackends(t, func(t *testing.T, st annAndShares) {
		m := newShareSite(t, st)
		csrf := m.token("/shares")
		logged := m.logs.Len()
		status, loc, _ := m.setCap(csrf, url.Values{"daily_cap": {" 250 "}})
		if status != 303 || loc != "/shares" {
			t.Fatalf("set: %d %q", status, loc)
		}
		if m.cap() != 250 {
			t.Errorf("stored cap = %d, want 250", m.cap())
		}
		line := m.logs.String()[logged:]
		if !strings.Contains(line, "share daily cap changed") || !strings.Contains(line, "old=1000") || !strings.Contains(line, "new=250") ||
			!strings.Contains(line, "maintainer@example.com") {
			t.Errorf("audit line = %q", line)
		}
		if got := todayLine.FindStringSubmatch(m.do(req{path: "/shares"}).Body.String()); got == nil || got[2] != "250" {
			t.Errorf("page after the change: %v", got)
		}
		// The ends of the range.
		for _, ok := range []string{"1", "100000"} {
			if status, _, body := m.setCap(csrf, url.Values{"daily_cap": {ok}}); status != 303 {
				t.Errorf("%s: %d %s", ok, status, body)
			}
		}
	})
}

func TestSettingTheCapRefusesBadValuesAndChangesNothing(t *testing.T) {
	shareBackends(t, func(t *testing.T, st annAndShares) {
		m := newShareSite(t, st)
		csrf := m.token("/shares")
		if status, _, _ := m.setCap(csrf, url.Values{"daily_cap": {"500"}}); status != 303 {
			t.Fatal(status)
		}
		logged := m.logs.Len()
		for name, form := range map[string]url.Values{
			"empty":     {"daily_cap": {""}},
			"missing":   {},
			"zero":      {"daily_cap": {"0"}},
			"negative":  {"daily_cap": {"-5"}},
			"too big":   {"daily_cap": {"100001"}},
			"huge":      {"daily_cap": {strings.Repeat("9", 40)}},
			"text":      {"daily_cap": {"12x"}},
			"decimal":   {"daily_cap": {"1.5"}},
			"exponent":  {"daily_cap": {"1e3"}},
			"plus":      {"daily_cap": {"+5"}},
			"repeated":  {"daily_cap": {"10", "20"}},
			"non ascii": {"daily_cap": {"٣٠"}},
		} {
			status, _, body := m.setCap(csrf, form)
			if status != 422 || !strings.Contains(body, `role="alert"`) || !strings.Contains(body, "Nothing was changed") {
				t.Errorf("%s: %d\n%s", name, status, body)
			}
			if m.cap() != 500 {
				t.Errorf("%s: the cap is now %d", name, m.cap())
			}
		}
		if strings.Contains(m.logs.String()[logged:], "share daily cap changed") {
			t.Error("a refused change was logged as done")
		}
	})
}

func TestSettingTheCapNeedsTheCSRFProof(t *testing.T) {
	m := newShareSite(t, storetest.NewFake())
	for _, csrf := range []string{"", "deadbeef"} {
		if status, _, _ := m.setCap(csrf, url.Values{"daily_cap": {"5"}}); status != 403 {
			t.Errorf("csrf %q: %d, want 403", csrf, status)
		}
	}
	if m.cap() != 1000 {
		t.Errorf("the cap changed without proof: %d", m.cap())
	}
	if rec := m.do(req{method: "POST", path: "/shares/cap", form: url.Values{"daily_cap": {"5"}}, noToken: true}); rec.Code != 403 {
		t.Errorf("without Access token: %d", rec.Code)
	}
}
