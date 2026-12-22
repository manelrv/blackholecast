package admin_test

import (
	"bytes"
	"context"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"blackholecast/server/internal/access/accesstest"
	"blackholecast/server/internal/admin"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
	"blackholecast/server/internal/store/storetest"
)

type bothStores interface {
	store.AnnouncementStore
	store.MinBuildStore
}

type minSite struct {
	*site
	mb      store.MinBuildStore
	changed atomic.Int32 // times the in-process minimum build cache was dropped
}

func newMinSite(t *testing.T, st bothStores, mb store.MinBuildStore) *minSite {
	t.Helper()
	m := &minSite{site: &site{t: t, st: st, issuer: accesstest.New(t), logs: &bytes.Buffer{}}, mb: mb}
	h, err := admin.New(admin.Config{
		Host: host, Verifier: m.issuer.Verifier(t, "maintainer@example.com"), Store: st, MinBuilds: mb,
		Invalidate: func() { m.invalid.Add(1) }, InvalidateMinBuilds: func() { m.changed.Add(1) },
		Now: func() time.Time { return now }, Logger: slog.New(slog.NewTextHandler(m.logs, nil)),
	})
	if err != nil {
		t.Fatal(err)
	}
	m.h = h
	return m
}

func minBackends(t *testing.T, f func(t *testing.T, st bothStores)) {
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

func (m *minSite) limits() map[string]store.BuildLimit {
	m.t.Helper()
	l, err := m.mb.BuildLimits(context.Background())
	if err != nil {
		m.t.Fatal(err)
	}
	return l
}

func (m *minSite) seen(platform string, build int) {
	m.t.Helper()
	if err := m.mb.RaiseHighestBuild(context.Background(), platform, build, now); err != nil {
		m.t.Fatal(err)
	}
}

func (m *minSite) set(platform, value string) *httptest.ResponseRecorder {
	m.t.Helper()
	return m.do(req{method: "POST", path: "/min-build", form: url.Values{
		"csrf": {m.token("/min-build")}, "platform": {platform}, "min_build": {value}}})
}

func TestMinBuildPageShowsEveryPlatform(t *testing.T) {
	minBackends(t, func(t *testing.T, st bothStores) {
		m := newMinSite(t, st, st)
		m.seen("ios", 31)
		m.seen("android", 12)
		if err := st.SetMinBuild(context.Background(), "android", 10, now); err != nil {
			t.Fatal(err)
		}
		rec := m.do(req{path: "/min-build"})
		if rec.Code != 200 {
			t.Fatalf("status %d", rec.Code)
		}
		body := rec.Body.String()
		for _, p := range store.AppPlatforms {
			if !strings.Contains(body, "<code>"+p+"</code>") {
				t.Errorf("page lacks platform %s", p)
			}
		}
		for _, want := range []string{">31<", ">12<", ">10<", "None"} {
			if !strings.Contains(body, want) {
				t.Errorf("page lacks %q:\n%s", want, body)
			}
		}
		if !strings.Contains(body, `href="/"`) {
			t.Error("no way back to the announcements")
		}
	})
}

func TestAnnouncementsPageLinksToMinBuild(t *testing.T) {
	st := storetest.NewFake()
	m := newMinSite(t, st, st)
	if body := m.do(req{path: "/"}).Body.String(); !strings.Contains(body, `href="/min-build"`) {
		t.Error("the announcements list does not link to the minimum build page")
	}
	// Without the store of minimums there is no page and no link.
	s := newSite(t, storetest.NewFake())
	if body := s.do(req{path: "/"}).Body.String(); strings.Contains(body, "/min-build") {
		t.Error("link shown although the page is off")
	}
	if rec := s.do(req{path: "/min-build"}); rec.Code != 404 {
		t.Errorf("page off: status %d, want 404", rec.Code)
	}
}

func TestSettingTheMinimumBuildRoundTrip(t *testing.T) {
	minBackends(t, func(t *testing.T, st bothStores) {
		m := newMinSite(t, st, st)
		m.seen("ios", 30)
		rec := m.set("ios", " 25 ")
		if rec.Code != 303 || rec.Header().Get("Location") != "/min-build" {
			t.Fatalf("set: %d %q", rec.Code, rec.Header().Get("Location"))
		}
		if got := m.limits()["ios"]; got.MinBuild != 25 || got.HighestSeen != 30 || !got.MinSetAt.Equal(now) {
			t.Errorf("stored = %+v", got)
		}
		if n := m.changed.Load(); n != 1 {
			t.Errorf("cache dropped %d times, want 1", n)
		}
		if body := m.do(req{path: "/min-build"}).Body.String(); !strings.Contains(body, ">25<") {
			t.Errorf("page does not show 25:\n%s", body)
		}
		// 0 removes the minimum.
		if rec := m.set("ios", "0"); rec.Code != 303 {
			t.Fatalf("remove: %d", rec.Code)
		}
		if got := m.limits()["ios"]; got.MinBuild != 0 || got.HighestSeen != 30 {
			t.Errorf("after removal = %+v", got)
		}
		if n := m.changed.Load(); n != 2 {
			t.Errorf("cache dropped %d times, want 2", n)
		}
		// Another platform's minimum is untouched.
		if _, ok := m.limits()["android"]; ok {
			t.Error("android got a row")
		}
	})
}

func TestMinimumAboveTheHighestSeenBuildIsRefused(t *testing.T) {
	minBackends(t, func(t *testing.T, st bothStores) {
		m := newMinSite(t, st, st)
		m.seen("ios", 30)
		if rec := m.set("ios", "20"); rec.Code != 303 {
			t.Fatalf("set 20: %d", rec.Code)
		}
		logged := m.logs.Len()
		changed := m.changed.Load()
		before := m.limits()["ios"]
		rec := m.set("ios", "31")
		if rec.Code != 422 {
			t.Fatalf("status %d, want 422", rec.Code)
		}
		body := rec.Body.String()
		if !strings.Contains(body, "role=\"alert\"") || !strings.Contains(body, "highest build seen") || !strings.Contains(body, "30") || !strings.Contains(body, "Nothing was changed") {
			t.Errorf("the refusal does not explain itself:\n%s", body)
		}
		if after := m.limits()["ios"]; after != before {
			t.Errorf("a refused write changed %+v to %+v", before, after)
		}
		if m.changed.Load() != changed {
			t.Error("a refused write dropped the cache")
		}
		if strings.Contains(m.logs.String()[logged:], "minimum build changed") {
			t.Error("a refused write was logged as a change")
		}
		// Nothing seen for a platform: any minimum is refused.
		if rec := m.set("linux", "1"); rec.Code != 422 {
			t.Errorf("linux with nothing seen: %d, want 422", rec.Code)
		}
		if _, ok := m.limits()["linux"]; ok {
			t.Error("a refused write created a row")
		}
	})
}

func TestMinimumBuildInputIsValidated(t *testing.T) {
	minBackends(t, func(t *testing.T, st bothStores) {
		m := newMinSite(t, st, st)
		m.seen("ios", 30)
		for name, f := range map[string][2]string{
			"unknown platform":  {"web", "5"},
			"upper-case":        {"IOS", "5"},
			"empty platform":    {"", "5"},
			"empty build":       {"ios", ""},
			"text":              {"ios", "abc"},
			"negative":          {"ios", "-1"},
			"decimal":           {"ios", "5.5"},
			"sign":              {"ios", "+5"},
			"over the maximum":  {"ios", "2147483648"},
			"huge":              {"ios", strings.Repeat("9", 40)},
			"embedded newlines": {"ios", "5\n6"},
		} {
			if rec := m.set(f[0], f[1]); rec.Code != 422 {
				t.Errorf("%s: status %d, want 422", name, rec.Code)
			}
		}
		if got := m.limits(); len(got) != 1 || got["ios"].MinBuild != 0 {
			t.Errorf("refused input changed the store: %+v", got)
		}
		if m.changed.Load() != 0 {
			t.Error("refused input dropped the cache")
		}
	})
}

func TestMinimumBuildWritesNeedAccessAndTheCSRFProof(t *testing.T) {
	st := storetest.NewFake()
	m := newMinSite(t, st, st)
	m.seen("ios", 30)
	good := m.token("/min-build")
	form := func(csrf string) url.Values {
		return url.Values{"csrf": {csrf}, "platform": {"ios"}, "min_build": {"20"}}
	}
	for name, r := range map[string]req{
		"page without Access":  {path: "/min-build", noToken: true},
		"write without Access": {method: "POST", path: "/min-build", form: form(good), noToken: true},
		"no origin":            {method: "POST", path: "/min-build", form: form(good), noOrigin: true},
		"foreign origin":       {method: "POST", path: "/min-build", form: form(good), headers: map[string]string{"Origin": "https://evil.example"}},
		"cross-site":           {method: "POST", path: "/min-build", form: form(good), headers: map[string]string{"Sec-Fetch-Site": "cross-site"}},
		"no csrf":              {method: "POST", path: "/min-build", form: url.Values{"platform": {"ios"}, "min_build": {"20"}}},
		"bad csrf":             {method: "POST", path: "/min-build", form: form("00" + good[2:])},
		"another session":      {method: "POST", path: "/min-build", form: form(good), sub: "user-2"},
		"not allowlisted":      {path: "/min-build", user: "intruder@example.com"},
	} {
		if rec := m.do(r); rec.Code != 403 {
			t.Errorf("%s: status %d, want 403", name, rec.Code)
		}
	}
	for _, method := range []string{"PUT", "DELETE", "PATCH"} {
		if rec := m.do(req{method: method, path: "/min-build", form: form(good)}); rec.Code == 303 || rec.Code == 200 {
			t.Errorf("%s: status %d, a write that is not POST was served", method, rec.Code)
		}
	}
	if got := m.limits()["ios"].MinBuild; got != 0 {
		t.Errorf("refused writes stored a minimum of %d", got)
	}
	if m.changed.Load() != 0 {
		t.Error("refused writes dropped the cache")
	}
}

func TestMinimumBuildChangeIsLoggedWithoutTheEmail(t *testing.T) {
	st := storetest.NewFake()
	m := newMinSite(t, st, st)
	m.seen("android", 50)
	m.set("android", "40")
	m.set("android", "45")
	m.set("android", "0")
	out := m.logs.String()
	for _, want := range []string{
		`msg="minimum build changed" platform=android old=0 new=40`,
		`msg="minimum build changed" platform=android old=40 new=45`,
		`msg="minimum build changed" platform=android old=45 new=0`,
	} {
		if !strings.Contains(out, want) {
			t.Errorf("log lacks %q:\n%s", want, out)
		}
	}
	if strings.Contains(out, "maintainer@example.com") || strings.Contains(out, "@") {
		t.Errorf("the log has an email:\n%s", out)
	}
}

type failingMin struct {
	bothStores
	read, write bool
}

func (f failingMin) BuildLimits(ctx context.Context) (map[string]store.BuildLimit, error) {
	if f.read {
		return nil, errBoom
	}
	return f.bothStores.BuildLimits(ctx)
}

func (f failingMin) SetMinBuild(ctx context.Context, p string, n int, at time.Time) error {
	if f.write {
		return errBoom
	}
	return f.bothStores.SetMinBuild(ctx, p, n, at)
}

func TestMinimumBuildStoreFailureIsAContainedPage(t *testing.T) {
	fake := storetest.NewFake()
	if err := fake.RaiseHighestBuild(context.Background(), "ios", 30, now); err != nil {
		t.Fatal(err)
	}
	f := failingMin{bothStores: fake, read: true}
	m := newMinSite(t, f, f)
	if rec := m.do(req{path: "/min-build"}); rec.Code != http.StatusInternalServerError || strings.Contains(rec.Body.String(), "secret") || strings.Contains(m.logs.String(), "secret") {
		t.Errorf("read: %d %q log %q", rec.Code, rec.Body, m.logs)
	}
	w := failingMin{bothStores: fake, write: true}
	m = newMinSite(t, w, w)
	rec := m.set("ios", "20")
	if rec.Code != http.StatusInternalServerError || strings.Contains(rec.Body.String(), "secret") || strings.Contains(m.logs.String(), "secret") || m.changed.Load() != 0 {
		t.Errorf("write: %d %q log %q", rec.Code, rec.Body, m.logs)
	}
	if got := m.limits()["ios"].MinBuild; got != 0 {
		t.Errorf("failed write left a minimum of %d", got)
	}
}

func TestRepeatedMinimumBuildFieldsAreRefused(t *testing.T) {
	minBackends(t, func(t *testing.T, st bothStores) {
		m := newMinSite(t, st, st)
		m.seen("ios", 100)
		m.seen("android", 100)
		for name, f := range map[string]url.Values{
			"repeated build":    {"platform": {"ios"}, "min_build": {"21", "61"}},
			"repeated platform": {"platform": {"ios", "android"}, "min_build": {"21"}},
			"build twice, same": {"platform": {"ios"}, "min_build": {"21", "21"}},
		} {
			f.Set("csrf", m.token("/min-build"))
			if rec := m.do(req{method: "POST", path: "/min-build", form: f}); rec.Code != 422 {
				t.Errorf("%s: status %d, want 422", name, rec.Code)
			}
		}
		for p, l := range m.limits() {
			if l.MinBuild != 0 {
				t.Errorf("%s: refused input changed the minimum to %d", p, l.MinBuild)
			}
		}
		if m.changed.Load() != 0 {
			t.Error("refused input dropped the cache")
		}
		if strings.Contains(m.logs.String(), "minimum build changed") {
			t.Errorf("refused input was logged: %s", m.logs)
		}
	})
}

func TestOmittedMinimumBuildFieldsKeepTheirOwnMessages(t *testing.T) {
	minBackends(t, func(t *testing.T, st bothStores) {
		m := newMinSite(t, st, st)
		m.seen("ios", 100)
		for name, c := range map[string]struct {
			form url.Values
			want string
		}{
			"no platform":  {url.Values{"min_build": {"21"}}, "The platform must be one of"},
			"no min_build": {url.Values{"platform": {"ios"}}, "must be a whole number from 0 to"},
		} {
			c.form.Set("csrf", m.token("/min-build"))
			rec := m.do(req{method: "POST", path: "/min-build", form: c.form})
			if rec.Code != 422 || !strings.Contains(rec.Body.String(), c.want) {
				t.Errorf("%s: status %d, want 422 with %q", name, rec.Code, c.want)
			}
		}
		if m.limits()["ios"].MinBuild != 0 || m.changed.Load() != 0 {
			t.Error("refused input changed something")
		}
	})
}
