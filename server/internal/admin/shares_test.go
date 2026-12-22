package admin_test

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"net/url"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/access/accesstest"
	"blackholecast/server/internal/admin"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
	"blackholecast/server/internal/store/storetest"
)

type annAndShares interface {
	store.AnnouncementStore
	store.ShareStore
}

type shareSite struct {
	*site
	sh store.ShareStore
}

func newShareSite(t *testing.T, st annAndShares) *shareSite {
	t.Helper()
	m := &shareSite{site: &site{t: t, st: st, issuer: accesstest.New(t), logs: &bytes.Buffer{}}, sh: st}
	h, err := admin.New(admin.Config{
		Host: host, Verifier: m.issuer.Verifier(t, "maintainer@example.com"), Store: st, Shares: st,
		Now: func() time.Time { return now }, Logger: slog.New(slog.NewTextHandler(m.logs, nil)),
	})
	if err != nil {
		t.Fatal(err)
	}
	m.h = h
	return m
}

func shareBackends(t *testing.T, f func(t *testing.T, st annAndShares)) {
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

const feedSecret = "https://feeds.example.com/private-feed-9f3a.xml"

func (m *shareSite) seed(code string) {
	m.t.Helper()
	s := store.Share{Code: code, Kind: "episode", FeedURL: feedSecret, EpisodeGUID: "g-" + code, Title: "Episode <One>", PodcastTitle: "Show Name"}
	if _, _, err := m.sh.UpsertShare(context.Background(), s, now); err != nil {
		m.t.Fatal(err)
	}
}

func (m *shareSite) get(code string) error {
	_, err := m.sh.GetShare(context.Background(), code)
	return err
}

func TestSharesPageNeedsTheStoreAndIsLinked(t *testing.T) {
	st := storetest.NewFake()
	m := newShareSite(t, st)
	if body := m.do(req{path: "/"}).Body.String(); !strings.Contains(body, `href="/shares"`) {
		t.Error("the announcements list does not link to the shares page")
	}
	rec := m.do(req{path: "/shares"})
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `name="code"`) || !strings.Contains(rec.Body.String(), `href="/"`) {
		t.Errorf("page: %d\n%s", rec.Code, rec.Body)
	}
	// Without the share store: no page and no link.
	s := newSite(t, storetest.NewFake())
	if body := s.do(req{path: "/"}).Body.String(); strings.Contains(body, "/shares") {
		t.Error("link shown although the page is off")
	}
	for _, p := range []string{"/shares", "/shares/takedown?code=abcdefgh2"} {
		if rec := s.do(req{path: p}); rec.Code != 404 {
			t.Errorf("%s off: %d, want 404", p, rec.Code)
		}
	}
}

func TestTakedownConfirmShowsTheRecordWithoutItsFeed(t *testing.T) {
	shareBackends(t, func(t *testing.T, st annAndShares) {
		m := newShareSite(t, st)
		m.seed("abcdefgh2")
		rec := m.do(req{path: "/shares/takedown?code=%20abcdefgh2%20"})
		body := rec.Body.String()
		if rec.Code != 200 {
			t.Fatalf("status %d\n%s", rec.Code, body)
		}
		for _, want := range []string{"abcdefgh2", "Episode &lt;One&gt;", "episode", "Show Name", `action="/shares/takedown"`} {
			if !strings.Contains(body, want) {
				t.Errorf("confirm page lacks %q:\n%s", want, body)
			}
		}
		if strings.Contains(body, "feeds.example.com") || strings.Contains(body, "private-feed") {
			t.Errorf("confirm page shows the feed URL:\n%s", body)
		}
		wantCacheNote(t, "confirm page", body, "abcdefgh2")
		if err := m.get("abcdefgh2"); err != nil {
			t.Errorf("looking must not take down: %v", err)
		}
	})
}

func TestTakedownConfirmRefusesUnknownMalformedAndGoneCodes(t *testing.T) {
	shareBackends(t, func(t *testing.T, st annAndShares) {
		m := newShareSite(t, st)
		m.seed("abcdefgh2")
		if err := st.TakeDownShare(context.Background(), "abcdefgh2", now); err != nil {
			t.Fatal(err)
		}
		for name, code := range map[string]string{"unknown": "zzzzzzzz9", "malformed": "NOT A CODE", "empty": "", "long": strings.Repeat("a", 500), "taken down": "abcdefgh2"} {
			rec := m.do(req{path: "/shares/takedown?code=" + url.QueryEscape(code)})
			body := rec.Body.String()
			if rec.Code != 422 || !strings.Contains(body, `role="alert"`) || !strings.Contains(body, `name="code"`) {
				t.Errorf("%s: %d\n%s", name, rec.Code, body)
			}
		}
	})
}

func (m *shareSite) post(code string, csrf string) (status int, location string) {
	m.t.Helper()
	rec := m.do(req{method: "POST", path: "/shares/takedown", form: url.Values{"csrf": {csrf}, "code": {code}}})
	return rec.Code, rec.Header().Get("Location")
}

func TestTakedownRemovesTheShareAndKeepsTheCodeGone(t *testing.T) {
	shareBackends(t, func(t *testing.T, st annAndShares) {
		m := newShareSite(t, st)
		m.seed("abcdefgh2")
		m.seed("keepthis99")
		csrf := m.token("/shares/takedown?code=abcdefgh2")
		logged := m.logs.Len()
		status, loc := m.post("abcdefgh2", csrf)
		if status != 303 || loc != "/shares?done=1" {
			t.Fatalf("takedown: %d %q", status, loc)
		}
		if err := m.get("abcdefgh2"); !errors.Is(err, store.ErrShareGone) {
			t.Errorf("after takedown: %v, want ErrShareGone", err)
		}
		if err := m.get("keepthis99"); err != nil {
			t.Errorf("another share was touched: %v", err)
		}
		line := m.logs.String()[logged:]
		if !strings.Contains(line, "share taken down") || !strings.Contains(line, "maintainer@example.com") || strings.Contains(line, "abcdefgh2") {
			t.Errorf("audit line = %q (publisher yes, code no)", line)
		}
		body := m.do(req{path: "/shares?done=1"}).Body.String()
		if !strings.Contains(body, "taken down") {
			t.Errorf("the page does not confirm:\n%s", body)
		}
		wantCacheNote(t, "done page", body, "&lt;code&gt;")
		// Again: nothing to take down.
		if status, _ := m.post("abcdefgh2", csrf); status != 404 {
			t.Errorf("second takedown: %d, want 404", status)
		}
	})
}

func TestTakedownOfAnUnknownCodeIs404AndWritesNothing(t *testing.T) {
	shareBackends(t, func(t *testing.T, st annAndShares) {
		m := newShareSite(t, st)
		m.seed("abcdefgh2") // only for a CSRF token: the confirm page of a record carries it
		csrf := m.token("/shares/takedown?code=abcdefgh2")
		logged := m.logs.Len()
		if status, _ := m.post("zzzzzzzz9", csrf); status != 404 {
			t.Errorf("unknown: %d, want 404", status)
		}
		for _, bad := range []string{"", "NOT A CODE", strings.Repeat("a", 500)} {
			if status, _ := m.post(bad, csrf); status != 422 && status != 404 {
				t.Errorf("%q: %d, want 422 or 404", bad, status)
			}
		}
		if err := m.get("zzzzzzzz9"); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("a refused takedown left a tombstone: %v", err)
		}
		if strings.Contains(m.logs.String()[logged:], "share taken down") {
			t.Error("a refused takedown was logged as done")
		}
	})
}

func TestTakedownNeedsAccessAndTheCSRFProof(t *testing.T) {
	st := storetest.NewFake()
	m := newShareSite(t, st)
	m.seed("abcdefgh2")
	good := m.token("/shares/takedown?code=abcdefgh2")
	form := func(csrf string) url.Values { return url.Values{"csrf": {csrf}, "code": {"abcdefgh2"}} }
	for name, r := range map[string]req{
		"write without Access": {method: "POST", path: "/shares/takedown", form: form(good), noToken: true},
		"no origin":            {method: "POST", path: "/shares/takedown", form: form(good), noOrigin: true},
		"foreign origin":       {method: "POST", path: "/shares/takedown", form: form(good), headers: map[string]string{"Origin": "https://evil.example"}},
		"cross-site":           {method: "POST", path: "/shares/takedown", form: form(good), headers: map[string]string{"Sec-Fetch-Site": "cross-site"}},
		"no csrf":              {method: "POST", path: "/shares/takedown", form: url.Values{"code": {"abcdefgh2"}}},
		"bad csrf":             {method: "POST", path: "/shares/takedown", form: form("00" + good[2:])},
		"another session":      {method: "POST", path: "/shares/takedown", form: form(good), sub: "user-2"},
		"page without Access":  {path: "/shares", noToken: true},
		"not allowlisted":      {path: "/shares", user: "intruder@example.com"},
	} {
		if rec := m.do(r); rec.Code != 403 {
			t.Errorf("%s: status %d, want 403", name, rec.Code)
		}
	}
	for _, method := range []string{"PUT", "DELETE", "PATCH"} {
		if rec := m.do(req{method: method, path: "/shares/takedown", form: form(good)}); rec.Code == 303 || rec.Code == 200 {
			t.Errorf("%s: status %d, a write that is not POST was served", method, rec.Code)
		}
	}
	if err := m.get("abcdefgh2"); err != nil {
		t.Errorf("refused requests changed the share: %v", err)
	}
}

type failingShares struct{ store.ShareStore }

func (failingShares) TakeDownShare(context.Context, string, time.Time) error {
	return errors.New("boom postgres://secret")
}

func TestTakedownStoreFailureIsAContainedPage(t *testing.T) {
	fake := storetest.NewFake()
	m := &shareSite{site: &site{t: t, st: fake, issuer: accesstest.New(t), logs: &bytes.Buffer{}}}
	h, err := admin.New(admin.Config{Host: host, Verifier: m.issuer.Verifier(t, "maintainer@example.com"), Store: fake,
		Shares: failingShares{fake}, Now: func() time.Time { return now }, Logger: slog.New(slog.NewTextHandler(m.logs, nil))})
	if err != nil {
		t.Fatal(err)
	}
	m.h, m.sh = h, fake
	m.seed("abcdefgh2")
	rec := m.do(req{method: "POST", path: "/shares/takedown", form: url.Values{"csrf": {m.token("/shares/takedown?code=abcdefgh2")}, "code": {"abcdefgh2"}}})
	if rec.Code != 500 || strings.Contains(rec.Body.String(), "secret") || strings.Contains(m.logs.String(), "secret") {
		t.Errorf("%d %q logs %q", rec.Code, rec.Body, m.logs)
	}
}

// A copy cached before a takedown can outlive it (page 5 minutes, cover up to a
// day in browsers and Cloudflare): the maintainer is told, with the two URLs to
// purge when it is urgent.
func wantCacheNote(t *testing.T, where, body, code string) {
	t.Helper()
	for _, want := range []string{"up to a day", "https://share.blackholecast.com/" + code, "https://share.blackholecast.com/" + code + "/cover", "Cloudflare"} {
		if !strings.Contains(body, want) {
			t.Errorf("%s lacks %q:\n%s", where, want, body)
		}
	}
}

// The confirmation shows what the code points to, but never the feed URL, even
// when the title or the podcast title quotes it.
func TestTakedownConfirmHidesTheFeedURLQuotedInTitles(t *testing.T) {
	shareBackends(t, func(t *testing.T, st annAndShares) {
		m := newShareSite(t, st)
		s := store.Share{Code: "abcdefgh2", Kind: "episode", FeedURL: feedSecret, EpisodeGUID: "g", Title: "Hear " + feedSecret + " now", PodcastTitle: "Show at " + feedSecret}
		if _, _, err := m.sh.UpsertShare(context.Background(), s, now); err != nil {
			t.Fatal(err)
		}
		body := m.do(req{path: "/shares/takedown?code=abcdefgh2"}).Body.String()
		if strings.Contains(body, feedSecret) || strings.Contains(body, "private-feed") {
			t.Errorf("confirm page shows the feed URL:\n%s", body)
		}
		if !strings.Contains(body, "Hear  now") || !strings.Contains(body, "Show at") {
			t.Errorf("confirm page lost the rest of the titles:\n%s", body)
		}
	})
}
