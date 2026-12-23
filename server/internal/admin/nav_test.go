package admin_test

import (
	"bytes"
	"context"
	"log/slog"
	"regexp"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/access/accesstest"
	"blackholecast/server/internal/admin"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

// navLinks is the set of hrefs inside the page's <nav>.
func navLinks(t *testing.T, body string) []string {
	t.Helper()
	m := regexp.MustCompile(`(?s)<nav[^>]*>(.*?)</nav>`).FindStringSubmatch(body)
	if m == nil {
		t.Fatalf("no <nav> on the page:\n%s", body)
	}
	var out []string
	for _, a := range regexp.MustCompile(`href="([^"]*)"`).FindAllStringSubmatch(m[1], -1) {
		out = append(out, a[1])
	}
	return out
}

func fullSite(t *testing.T, st *storetest.Fake) *site {
	t.Helper()
	s := &site{t: t, st: st, issuer: accesstest.New(t), logs: &bytes.Buffer{}}
	h, err := admin.New(admin.Config{
		Host: host, Verifier: s.issuer.Verifier(t, "maintainer@example.com"), Store: st, MinBuilds: st, Shares: st, LoginMail: st,
		Now: func() time.Time { return now }, Logger: slog.New(slog.NewTextHandler(s.logs, nil)),
	})
	if err != nil {
		t.Fatal(err)
	}
	s.h = h
	return s
}

// S12 of odd/tasks/launch-fixes.md: every page links to every section, so the
// maintainer never has to type a path.
func TestEveryPageLinksToEverySection(t *testing.T) {
	st := storetest.NewFake()
	s := fullSite(t, st)
	a := store.Announcement{ID: "one", Kind: "info", StartsAt: now.Add(-time.Hour), EndsAt: now.Add(time.Hour), Texts: store.Texts{EN: store.Text{Title: "T", Body: "b"}}}
	if err := st.CreateAnnouncement(context.Background(), a, now); err != nil {
		t.Fatal(err)
	}
	if _, _, err := st.UpsertShare(context.Background(), store.Share{Code: "abcdefgh2", Kind: "radio", StationID: "curated:x", Title: "Radio"}, now); err != nil {
		t.Fatal(err)
	}
	want := []string{"/", "/shares", "/min-build", "/login-mail"}
	for _, p := range []string{
		"/", "/announcements/new", "/announcements/one/edit", "/announcements/one/delete",
		"/min-build", "/shares", "/login-mail", "/shares/takedown?code=abcdefgh2", "/shares/takedown?code=nope",
	} {
		rec := s.do(req{path: p})
		if rec.Code != 200 && rec.Code != 422 {
			t.Errorf("%s: status %d", p, rec.Code)
			continue
		}
		got := navLinks(t, rec.Body.String())
		for _, w := range want {
			found := false
			for _, g := range got {
				found = found || g == w
			}
			if !found {
				t.Errorf("%s: nav %v lacks %s", p, got, w)
			}
		}
	}
}

func TestANavLinkIsLeftOutWhenItsPageIsOff(t *testing.T) {
	s := newSite(t, storetest.NewFake()) // announcements only
	got := navLinks(t, s.do(req{path: "/"}).Body.String())
	if strings.Join(got, " ") != "/" {
		t.Errorf("nav = %v, want only the announcements link", got)
	}
}
