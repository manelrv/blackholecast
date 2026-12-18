package admin_test

import (
	"bytes"
	"context"
	"errors"
	"html"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"regexp"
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

const host = "admin.test"

var now = time.Date(2026, 12, 18, 12, 0, 0, 0, time.UTC)

type site struct {
	t       *testing.T
	h       http.Handler
	st      store.AnnouncementStore
	issuer  *accesstest.Issuer
	logs    *bytes.Buffer
	invalid atomic.Int32
}

func newSite(t *testing.T, st store.AnnouncementStore, emails ...string) *site {
	t.Helper()
	s := &site{t: t, st: st, issuer: accesstest.New(t), logs: &bytes.Buffer{}}
	h, err := admin.New(admin.Config{
		Host: host, Verifier: s.issuer.Verifier(t, emails...), Store: st,
		Invalidate: func() { s.invalid.Add(1) }, Now: func() time.Time { return now },
		Logger: slog.New(slog.NewTextHandler(s.logs, nil)),
	})
	if err != nil {
		t.Fatal(err)
	}
	s.h = h
	return s
}

// backends runs f against the in-memory fake and, when TEST_DATABASE_URL is
// set, Postgres.
func backends(t *testing.T, f func(t *testing.T, st store.AnnouncementStore)) {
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

type req struct {
	method, path string
	form         url.Values
	user, sub    string // default maintainer@example.com / user-1
	noToken      bool
	headers      map[string]string
	noOrigin     bool
}

func (s *site) do(r req) *httptest.ResponseRecorder {
	s.t.Helper()
	if r.method == "" {
		r.method = "GET"
	}
	if r.user == "" {
		r.user = "maintainer@example.com"
	}
	if r.sub == "" {
		r.sub = "user-1"
	}
	var body *strings.Reader
	if r.form != nil {
		body = strings.NewReader(r.form.Encode())
	} else {
		body = strings.NewReader("")
	}
	q := httptest.NewRequest(r.method, r.path, body)
	q.Host = host
	if r.form != nil {
		q.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	if !r.noToken {
		q.Header.Set("Cf-Access-Jwt-Assertion", s.issuer.Token(s.t, r.user, r.sub))
	}
	if r.method == "POST" && !r.noOrigin {
		q.Header.Set("Origin", "https://"+host)
	}
	for k, v := range r.headers {
		if v == "" {
			q.Header.Del(k)
		} else {
			q.Header.Set(k, v)
		}
	}
	rec := httptest.NewRecorder()
	s.h.ServeHTTP(rec, q)
	return rec
}

var csrfRe = regexp.MustCompile(`name="csrf" value="([0-9a-f]+)"`)

// token reads the CSRF token the form page gives the default user.
func (s *site) token(path string) string {
	s.t.Helper()
	rec := s.do(req{path: path})
	m := csrfRe.FindStringSubmatch(rec.Body.String())
	if rec.Code != 200 || m == nil {
		s.t.Fatalf("GET %s: %d, no token in %q", path, rec.Code, rec.Body)
	}
	return m[1]
}

func goodForm(csrf string) url.Values {
	return url.Values{
		"csrf": {csrf}, "id": {"maint-2026-12"}, "kind": {"maintenance"}, "critical": {""},
		"starts_at": {"2026-12-20T10:00"}, "ends_at": {"2026-12-20T12:30"},
		"title_en": {"Planned maintenance"}, "body_en": {"The server restarts on Sunday."},
		"title_es": {"Mantenimiento"}, "body_es": {"El servidor se reinicia el domingo."},
		"link": {"https://blackholecast.com/status"}, "platforms": {"ios", "android"},
		"min_build": {"18"}, "max_build": {""}, "languages": {"en, es"},
	}
}

func (s *site) create(f url.Values) *httptest.ResponseRecorder {
	return s.do(req{method: "POST", path: "/announcements", form: f})
}

func (s *site) list() []store.Announcement {
	s.t.Helper()
	l, err := s.st.ListAnnouncements(context.Background())
	if err != nil {
		s.t.Fatal(err)
	}
	return l
}

func TestEveryAdminRequestNeedsAValidAccessToken(t *testing.T) {
	s := newSite(t, storetest.NewFake(), "maintainer@example.com")
	for name, r := range map[string]req{
		"no header":         {path: "/", noToken: true},
		"garbage header":    {path: "/", headers: map[string]string{"Cf-Access-Jwt-Assertion": "a.b.c"}},
		"not allowlisted":   {path: "/", user: "intruder@example.com"},
		"form without it":   {path: "/announcements/new", noToken: true},
		"write without it":  {method: "POST", path: "/announcements", form: goodForm("x"), noToken: true},
		"unknown path":      {path: "/nothing", noToken: true},
		"css":               {path: "/admin.css", noToken: true},
		"the cookie is not": {path: "/", noToken: true, headers: map[string]string{"Cookie": "CF_Authorization=" + s.issuer.Token(t, "maintainer@example.com", "u")}},
	} {
		rec := s.do(r)
		if rec.Code != 403 {
			t.Errorf("%s: status %d, want 403", name, rec.Code)
		}
		if b := strings.ToLower(rec.Body.String()); strings.Contains(b, "token") || strings.Contains(b, "email") || strings.Contains(b, "signature") || strings.Contains(b, "allow") {
			t.Errorf("%s: the 403 says why: %q", name, rec.Body)
		}
	}
	if n := len(s.list()); n != 0 {
		t.Errorf("a refused write stored %d announcements", n)
	}
	if rec := s.do(req{path: "/"}); rec.Code != 200 {
		t.Errorf("allowlisted maintainer: %d", rec.Code)
	}
}

func TestHostRouting(t *testing.T) {
	adminH := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("admin")) })
	apiH := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("api")) })
	h := admin.HostRouter("Admin.Example.com", adminH, apiH)
	for host, want := range map[string]string{
		"admin.example.com":      "admin",
		"ADMIN.example.com:443":  "admin",
		"admin.example.com.":     "admin",
		"api.example.com":        "api",
		"":                       "api",
		"admin.example.com.evil": "api",
		"x.admin.example.com":    "api",
		"localhost:8080":         "api",
	} {
		r := httptest.NewRequest("GET", "/", nil)
		r.Host = host
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, r)
		if rec.Body.String() != want {
			t.Errorf("Host %q reached %s, want %s", host, rec.Body, want)
		}
	}
}

func TestAdminHostServesNothingElse(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	for _, p := range []string{"/health", "/v1/announcements", "/v1/search/podcasts", "/announcements", "/announcements/x", "/robots.txt"} {
		if rec := s.do(req{path: p}); rec.Code != 404 && rec.Code != 405 {
			t.Errorf("GET %s on the admin host: %d", p, rec.Code)
		}
	}
}

func TestSettingsFromEnv(t *testing.T) {
	full := map[string]string{
		"BLACKHOLECAST_ADMIN_HOST":            "admin.blackholecast.com",
		"BLACKHOLECAST_ADMIN_TEAM_DOMAIN":     "https://team.cloudflareaccess.com",
		"BLACKHOLECAST_ADMIN_AUD":             "abc123",
		"BLACKHOLECAST_ADMIN_EMAILS":          " Me@Example.com, you@example.com ,",
		"BLACKHOLECAST_ADMIN_UNRELATED_EXTRA": "x",
	}
	get := func(m map[string]string) func(string) string { return func(k string) string { return m[k] } }
	st, ok := admin.SettingsFromEnv(get(full))
	if !ok || st.Host != "admin.blackholecast.com" || st.TeamDomain != "https://team.cloudflareaccess.com" || st.Audience != "abc123" ||
		strings.Join(st.Emails, "|") != "Me@Example.com|you@example.com" {
		t.Fatalf("full = %+v, %v", st, ok)
	}
	without := func(k string) map[string]string {
		m := map[string]string{}
		for a, b := range full {
			if a != k {
				m[a] = b
			}
		}
		return m
	}
	for _, k := range []string{"BLACKHOLECAST_ADMIN_HOST", "BLACKHOLECAST_ADMIN_TEAM_DOMAIN", "BLACKHOLECAST_ADMIN_AUD"} {
		if _, ok := admin.SettingsFromEnv(get(without(k))); ok {
			t.Errorf("enabled without %s", k)
		}
	}
	if _, ok := admin.SettingsFromEnv(get(map[string]string{"BLACKHOLECAST_ADMIN_EMAILS": "a@b.c"})); ok {
		t.Error("enabled with only the allowlist")
	}
	for name, mod := range map[string][2]string{
		"http team":     {"BLACKHOLECAST_ADMIN_TEAM_DOMAIN", "http://team.cloudflareaccess.com"},
		"other domain":  {"BLACKHOLECAST_ADMIN_TEAM_DOMAIN", "https://team.example.com"},
		"team path":     {"BLACKHOLECAST_ADMIN_TEAM_DOMAIN", "https://team.cloudflareaccess.com/x"},
		"team userinfo": {"BLACKHOLECAST_ADMIN_TEAM_DOMAIN", "https://a@team.cloudflareaccess.com"},
		"host scheme":   {"BLACKHOLECAST_ADMIN_HOST", "https://admin.blackholecast.com"},
		"host path":     {"BLACKHOLECAST_ADMIN_HOST", "admin.blackholecast.com/x"},
	} {
		m := without(mod[0])
		m[mod[0]] = mod[1]
		if _, ok := admin.SettingsFromEnv(get(m)); ok {
			t.Errorf("%s accepted", name)
		}
	}
	m := without("BLACKHOLECAST_ADMIN_EMAILS")
	m["BLACKHOLECAST_ADMIN_TEAM_DOMAIN"] = "https://team.cloudflareaccess.com/"
	if st, ok := admin.SettingsFromEnv(get(m)); !ok || st.TeamDomain != "https://team.cloudflareaccess.com" || len(st.Emails) != 0 {
		t.Errorf("trailing slash / no allowlist: %+v %v", st, ok)
	}
}

func TestSettingsWarningNamesVariablesNeverValues(t *testing.T) {
	var buf bytes.Buffer
	old := slog.Default()
	slog.SetDefault(slog.New(slog.NewTextHandler(&buf, nil)))
	defer slog.SetDefault(old)
	admin.SettingsFromEnv(func(k string) string {
		if k == "BLACKHOLECAST_ADMIN_AUD" {
			return "super-secret-aud"
		}
		return ""
	})
	out := buf.String()
	if !strings.Contains(out, "BLACKHOLECAST_ADMIN_HOST") || strings.Contains(out, "super-secret-aud") {
		t.Errorf("log = %q", out)
	}
}

func TestSecurityHeadersOnEveryResponse(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	want := map[string]string{
		"Content-Security-Policy": "default-src 'none'; style-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'",
		"Cache-Control":           "no-store",
		"Referrer-Policy":         "same-origin",
		"X-Content-Type-Options":  "nosniff",
	}
	for name, r := range map[string]req{
		"list": {path: "/"}, "form": {path: "/announcements/new"}, "css": {path: "/admin.css"},
		"403": {path: "/", noToken: true}, "404": {path: "/nothing"}, "405": {method: "PUT", path: "/"},
		"csrf refused": {method: "POST", path: "/announcements", form: goodForm("bad")},
		"created":      {method: "POST", path: "/announcements", form: goodForm(s.token("/announcements/new"))},
	} {
		rec := s.do(r)
		for k, v := range want {
			if got := rec.Header().Get(k); got != v {
				t.Errorf("%s (%d): %s = %q, want %q", name, rec.Code, k, got, v)
			}
		}
	}
}

func TestWritesRefuseWithoutTheCSRFProof(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	good := s.token("/announcements/new")
	for name, r := range map[string]req{
		"no origin":       {noOrigin: true, form: goodForm(good)},
		"foreign origin":  {form: goodForm(good), headers: map[string]string{"Origin": "https://evil.example"}},
		"null origin":     {form: goodForm(good), headers: map[string]string{"Origin": "null"}},
		"origin http":     {form: goodForm(good), headers: map[string]string{"Origin": "http://" + host}},
		"origin suffix":   {form: goodForm(good), headers: map[string]string{"Origin": "https://" + host + ".evil.example"}},
		"cross-site":      {form: goodForm(good), headers: map[string]string{"Sec-Fetch-Site": "cross-site"}},
		"same-site":       {form: goodForm(good), headers: map[string]string{"Sec-Fetch-Site": "same-site"}},
		"no token":        {form: func() url.Values { f := goodForm(good); f.Del("csrf"); return f }()},
		"bad token":       {form: goodForm("00" + good[2:])},
		"another session": {form: goodForm(good), sub: "user-2"},
		"another email":   {form: goodForm(good), user: "other@example.com"},
	} {
		r.method, r.path = "POST", "/announcements"
		if rec := s.do(r); rec.Code != 403 {
			t.Errorf("%s: status %d, want 403", name, rec.Code)
		}
	}
	if n := len(s.list()); n != 0 {
		t.Fatalf("%d announcements stored by refused writes", n)
	}
	if n := s.invalid.Load(); n != 0 {
		t.Errorf("cache invalidated %d times by refused writes", n)
	}
	// The proof of one write works for the others, and the proof itself passes.
	ok := goodForm(good)
	ok.Del("title_es")
	if rec := s.do(req{method: "POST", path: "/announcements", form: ok, headers: map[string]string{"Sec-Fetch-Site": "same-origin"}}); rec.Code != 422 && rec.Code != 303 {
		t.Errorf("valid proof: %d", rec.Code)
	}
}

func TestWritesAreOnlyPOST(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	for _, m := range []string{"PUT", "DELETE", "PATCH"} {
		for _, p := range []string{"/announcements", "/announcements/x", "/announcements/x/delete"} {
			if rec := s.do(req{method: m, path: p}); rec.Code != 405 && rec.Code != 404 {
				t.Errorf("%s %s: %d", m, p, rec.Code)
			}
		}
	}
	// A GET never changes anything, whatever its query says.
	s.do(req{path: "/announcements/x/delete?confirm=1"})
	s.do(req{path: "/?id=x&delete=1"})
	if len(s.list()) != 0 {
		t.Fatal("a GET wrote")
	}
}

func TestCreateEditDeleteRoundTrip(t *testing.T) {
	backends(t, func(t *testing.T, st store.AnnouncementStore) {
		s := newSite(t, st)
		rec := s.create(goodForm(s.token("/announcements/new")))
		if rec.Code != 303 || rec.Header().Get("Location") != "/" {
			t.Fatalf("create: %d %q %s", rec.Code, rec.Header().Get("Location"), rec.Body)
		}
		got, err := st.GetAnnouncement(context.Background(), "maint-2026-12")
		if err != nil {
			t.Fatal(err)
		}
		// 10:00 and 12:30 in Madrid in December are UTC+1.
		if !got.StartsAt.Equal(time.Date(2026, 12, 20, 9, 0, 0, 0, time.UTC)) || !got.EndsAt.Equal(time.Date(2026, 12, 20, 11, 30, 0, 0, time.UTC)) {
			t.Errorf("window %v - %v, want 09:00Z - 11:30Z", got.StartsAt, got.EndsAt)
		}
		if got.Kind != "maintenance" || got.Critical || got.Texts.EN.Title != "Planned maintenance" || got.Texts.ES == nil || got.Texts.ES.Title != "Mantenimiento" || got.Texts.CA != nil ||
			got.Link == nil || *got.Link != "https://blackholecast.com/status" || strings.Join(got.Platforms, ",") != "ios,android" ||
			got.MinBuild == nil || *got.MinBuild != 18 || got.MaxBuild != nil || strings.Join(got.Languages, ",") != "en,es" {
			t.Errorf("stored = %+v", got)
		}
		if n := s.invalid.Load(); n != 1 {
			t.Errorf("invalidations after create = %d", n)
		}

		// The edit form shows the stored values in Madrid time.
		page := s.do(req{path: "/announcements/maint-2026-12/edit"})
		for _, w := range []string{`value="2026-12-20T10:00"`, `value="2026-12-20T12:30"`, "Planned maintenance", `value="https://blackholecast.com/status"`, "Europe/Madrid"} {
			if !strings.Contains(page.Body.String(), w) {
				t.Errorf("edit page lacks %q", w)
			}
		}
		edit := goodForm(s.token("/announcements/maint-2026-12/edit"))
		edit.Set("title_en", "Maintenance moved")
		edit.Set("critical", "on")
		edit.Set("id", "ignored-the-path-wins")
		edit.Set("starts_at", "2026-07-01T10:00") // summer: UTC+2
		edit.Set("ends_at", "2026-07-01T11:00")
		edit.Del("platforms")
		edit.Set("title_es", "")
		edit.Set("body_es", "")
		if rec := s.do(req{method: "POST", path: "/announcements/maint-2026-12", form: edit}); rec.Code != 303 {
			t.Fatalf("edit: %d %s", rec.Code, rec.Body)
		}
		got, _ = st.GetAnnouncement(context.Background(), "maint-2026-12")
		if got.Texts.EN.Title != "Maintenance moved" || !got.Critical || got.Texts.ES != nil || len(got.Platforms) != 0 ||
			!got.StartsAt.Equal(time.Date(2026, 7, 1, 8, 0, 0, 0, time.UTC)) {
			t.Errorf("after edit = %+v", got)
		}
		if len(s.list()) != 1 {
			t.Errorf("the edit created another one: %d", len(s.list()))
		}
		if n := s.invalid.Load(); n != 2 {
			t.Errorf("invalidations after edit = %d", n)
		}

		// Delete: a confirmation page first, which deletes nothing.
		conf := s.do(req{path: "/announcements/maint-2026-12/delete"})
		if conf.Code != 200 || !strings.Contains(conf.Body.String(), "Maintenance moved") || len(s.list()) != 1 {
			t.Fatalf("confirmation: %d, %d stored", conf.Code, len(s.list()))
		}
		tok := csrfRe.FindStringSubmatch(conf.Body.String())[1]
		if rec := s.do(req{method: "POST", path: "/announcements/maint-2026-12/delete", form: url.Values{"csrf": {tok}}}); rec.Code != 303 {
			t.Fatalf("delete: %d %s", rec.Code, rec.Body)
		}
		if len(s.list()) != 0 {
			t.Error("not deleted")
		}
		if n := s.invalid.Load(); n != 3 {
			t.Errorf("invalidations after delete = %d", n)
		}
		// Gone: edit, confirmation and a second delete are 404.
		for _, r := range []req{{path: "/announcements/maint-2026-12/edit"}, {path: "/announcements/maint-2026-12/delete"},
			{method: "POST", path: "/announcements/maint-2026-12/delete", form: url.Values{"csrf": {tok}}},
			{method: "POST", path: "/announcements/maint-2026-12", form: edit}} {
			if rec := s.do(r); rec.Code != 404 {
				t.Errorf("%s %s of a deleted one: %d", r.method, r.path, rec.Code)
			}
		}
		if n := s.invalid.Load(); n != 3 {
			t.Errorf("a 404 invalidated the cache: %d", n)
		}
	})
}

func TestValidationErrorsShowNextToTheFieldAndKeepTheValues(t *testing.T) {
	backends(t, func(t *testing.T, st store.AnnouncementStore) {
		s := newSite(t, st)
		f := goodForm(s.token("/announcements/new"))
		f.Set("title_en", "<b>Typed & kept</b>")
		f.Set("body_en", "")
		f.Set("link", "http://insecure.example/")
		f.Set("starts_at", "tomorrow")
		f.Set("min_build", "abc")
		f.Set("languages", "en, ES")
		rec := s.create(f)
		if rec.Code != 422 {
			t.Fatalf("status %d", rec.Code)
		}
		body := rec.Body.String()
		for _, w := range []string{
			html.EscapeString("<b>Typed & kept</b>"), `value="maint-2026-12"`, `value="tomorrow"`, `value="abc"`, `value="http://insecure.example/"`,
			`value="en, ES"`, `Mantenimiento`,
		} {
			if !strings.Contains(body, w) {
				t.Errorf("typed value %q lost", w)
			}
		}
		if strings.Contains(body, "<b>Typed") {
			t.Error("typed value not escaped")
		}
		// Each error sits in the block of its own field.
		for _, id := range []string{"starts_at", "min_build"} {
			if !regexp.MustCompile(`(?s)id="err-` + id + `"[^>]*>[^<]+<`).MatchString(body) {
				t.Errorf("no error next to %s", id)
			}
		}
		if len(s.list()) != 0 || s.invalid.Load() != 0 {
			t.Error("a rejected form stored or invalidated")
		}

		// The store's Validate speaks for the rest, with the field it names.
		g := goodForm(f.Get("csrf"))
		g.Set("body_en", "")
		g.Set("link", "http://insecure.example/")
		rec = s.create(g)
		if rec.Code != 422 || !strings.Contains(rec.Body.String(), `id="err-body_en"`) {
			t.Errorf("body_en: %d", rec.Code)
		}
		g.Set("body_en", "ok")
		rec = s.create(g)
		if rec.Code != 422 || !strings.Contains(rec.Body.String(), `id="err-link"`) {
			t.Errorf("link: %d", rec.Code)
		}
		g = goodForm(f.Get("csrf"))
		g.Set("title_ca", "Només títol")
		if rec = s.create(g); rec.Code != 422 || !strings.Contains(rec.Body.String(), `id="err-body_ca"`) {
			t.Errorf("half a Catalan text: %d", rec.Code)
		}
		g = goodForm(f.Get("csrf"))
		g.Set("kind", "spam")
		if rec = s.create(g); rec.Code != 422 || !strings.Contains(rec.Body.String(), `id="err-kind"`) {
			t.Errorf("kind outside the allowlist: %d", rec.Code)
		}
		g = goodForm(f.Get("csrf"))
		g.Set("platforms", "ios")
		g.Add("platforms", "amiga")
		if rec = s.create(g); rec.Code != 422 || !strings.Contains(rec.Body.String(), `id="err-platforms"`) {
			t.Errorf("unknown platform: %d", rec.Code)
		}
		g = goodForm(f.Get("csrf"))
		g.Set("ends_at", "2026-12-20T09:00")
		if rec = s.create(g); rec.Code != 422 || !strings.Contains(rec.Body.String(), `id="err-ends_at"`) {
			t.Errorf("end before start: %d", rec.Code)
		}
		if len(s.list()) != 0 {
			t.Error("a rejected form stored")
		}
	})
}

func TestDuplicateIDIsAFieldErrorAndKeepsTheOriginal(t *testing.T) {
	backends(t, func(t *testing.T, st store.AnnouncementStore) {
		s := newSite(t, st)
		tok := s.token("/announcements/new")
		if rec := s.create(goodForm(tok)); rec.Code != 303 {
			t.Fatal(rec.Code)
		}
		f := goodForm(tok)
		f.Set("title_en", "Another")
		rec := s.create(f)
		if rec.Code != 422 || !strings.Contains(rec.Body.String(), `id="err-id"`) {
			t.Fatalf("%d", rec.Code)
		}
		if l := s.list(); len(l) != 1 || l[0].Texts.EN.Title != "Planned maintenance" {
			t.Errorf("the original changed: %+v", l)
		}
		if s.invalid.Load() != 1 {
			t.Errorf("invalidations = %d", s.invalid.Load())
		}
	})
}

func TestListGroupsCurrentScheduledAndEnded(t *testing.T) {
	st := storetest.NewFake()
	mk := func(id, kind string, crit bool, from, to time.Duration, title string) {
		a := store.Announcement{ID: id, Kind: kind, Critical: crit, StartsAt: now.Add(from), EndsAt: now.Add(to),
			Texts: store.Texts{EN: store.Text{Title: title, Body: "b"}}}
		if err := st.CreateAnnouncement(context.Background(), a, now); err != nil {
			t.Fatal(err)
		}
	}
	mk("now-one", "info", false, -time.Hour, time.Hour, "Current <script>alert(1)</script>")
	mk("now-critical", "update", true, -time.Hour, time.Hour, "Must update")
	mk("later-one", "feature", false, 48*time.Hour, 72*time.Hour, "Scheduled one")
	mk("old-one", "outage", false, -72*time.Hour, -48*time.Hour, "Ended one")
	s := newSite(t, st)
	rec := s.do(req{path: "/"})
	body := rec.Body.String()
	if rec.Code != 200 {
		t.Fatal(rec.Code)
	}
	cur, sch, end := strings.Index(body, `id="current"`), strings.Index(body, `id="scheduled"`), strings.Index(body, `id="ended"`)
	if !(cur >= 0 && cur < sch && sch < end) {
		t.Fatalf("sections out of order: %d %d %d", cur, sch, end)
	}
	where := func(needle string) int { return strings.Index(body, needle) }
	if !(where("now-one") > cur && where("now-one") < sch && where("now-critical") > cur && where("now-critical") < sch) ||
		!(where("later-one") > sch && where("later-one") < end) || !(where("old-one") > end) {
		t.Error("an announcement is in the wrong section")
	}
	if strings.Contains(body, "<script>alert") || !strings.Contains(body, "&lt;script&gt;") {
		t.Error("a title is not escaped")
	}
	if !strings.Contains(body, "Critical") || strings.Count(body, "Critical") < 1 {
		t.Error("critical not marked")
	}
	crit := body[where("now-critical"):]
	if i := strings.Index(crit, "</tr>"); !strings.Contains(crit[:i], "Critical") {
		t.Error("the critical row is not marked")
	}
	if one := body[where("now-one"):]; strings.Contains(one[:strings.Index(one, "</tr>")], "Critical") {
		t.Error("a non-critical row is marked")
	}
	if !strings.Contains(body, `href="/announcements/new"`) || !strings.Contains(body, `href="/announcements/now-one/edit"`) || !strings.Contains(body, `href="/announcements/now-one/delete"`) {
		t.Error("links to create, edit and delete missing")
	}
}

func TestAuditLogsPublisherAndIDNotText(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	f := goodForm(csrfOf(s, "pub@example.com", "/announcements/new"))
	f.Set("title_en", "Secret launch title")
	f.Set("body_en", "Secret launch body")
	s.do(req{method: "POST", path: "/announcements", form: f, user: "pub@example.com"})
	e := goodForm(csrfOf(s, "pub2@example.com", "/announcements/maint-2026-12/edit"))
	e.Set("title_en", "Another secret title")
	s.do(req{method: "POST", path: "/announcements/maint-2026-12", form: e, user: "pub2@example.com"})
	s.do(req{method: "POST", path: "/announcements/maint-2026-12/delete", form: url.Values{"csrf": {csrfOf(s, "pub3@example.com", "/announcements/maint-2026-12/delete")}}, user: "pub3@example.com"})
	out := s.logs.String()
	for _, w := range []string{"created", "updated", "deleted", "pub@example.com", "pub2@example.com", "pub3@example.com", "maint-2026-12"} {
		if !strings.Contains(out, w) {
			t.Errorf("audit lacks %q:\n%s", w, out)
		}
	}
	if strings.Count(out, "maint-2026-12") != 3 {
		t.Errorf("want one line per write:\n%s", out)
	}
	for _, leak := range []string{"Secret launch", "Another secret", "blackholecast.com/status"} {
		if strings.Contains(out, leak) {
			t.Errorf("the log has announcement text %q", leak)
		}
	}
	// A refused write logs no audit line.
	before := s.logs.Len()
	s.do(req{method: "POST", path: "/announcements", form: goodForm("bad")})
	if strings.Contains(s.logs.String()[before:], "created") {
		t.Error("a refused write was audited as done")
	}
}

func csrfOf(s *site, user, path string) string {
	s.t.Helper()
	rec := s.do(req{path: path, user: user})
	m := csrfRe.FindStringSubmatch(rec.Body.String())
	if m == nil {
		s.t.Fatalf("no token at %s (%d)", path, rec.Code)
	}
	return m[1]
}

// failing makes every store call fail with an error that must not reach the page.
type failing struct{ store.AnnouncementStore }

var errBoom = errors.New("boom: connection string postgres://secret")

func (failing) ListAnnouncements(context.Context) ([]store.Announcement, error) { return nil, errBoom }
func (failing) CreateAnnouncement(context.Context, store.Announcement, time.Time) error {
	return errBoom
}

func TestStoreFailureIsAContainedPage(t *testing.T) {
	s := newSite(t, failing{storetest.NewFake()})
	rec := s.do(req{path: "/"})
	if rec.Code != 500 || strings.Contains(rec.Body.String(), "secret") || strings.Contains(s.logs.String(), "secret") {
		t.Errorf("list: %d %q log %q", rec.Code, rec.Body, s.logs)
	}
	rec = s.create(goodForm(s.token("/announcements/new")))
	if rec.Code != 500 || strings.Contains(rec.Body.String(), "secret") || strings.Contains(s.logs.String(), "secret") || s.invalid.Load() != 0 {
		t.Errorf("create: %d %q", rec.Code, rec.Body)
	}
}

func TestTheFormOffersTheServersAllowlists(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	body := s.do(req{path: "/announcements/new"}).Body.String()
	for _, k := range store.AnnouncementKinds {
		if !strings.Contains(body, `value="`+k+`"`) {
			t.Errorf("kind %s missing", k)
		}
	}
	for _, p := range store.AnnouncementPlatforms {
		if !regexp.MustCompile(`type="checkbox"[^>]*name="platforms"[^>]*value="` + p + `"`).MatchString(body) {
			t.Errorf("platform checkbox %s missing", p)
		}
	}
	for _, w := range []string{"Europe/Madrid", `name="critical"`, `name="title_en"`, `name="body_es"`, `name="title_ca"`, `name="link"`, `name="min_build"`, `name="max_build"`, `name="languages"`, `<form method="post"`} {
		if !strings.Contains(body, w) {
			t.Errorf("form lacks %s", w)
		}
	}
	if strings.Contains(body, "<script") || strings.Contains(body, "style=") {
		t.Error("the page needs no script or inline style")
	}
	if css := s.do(req{path: "/admin.css"}); css.Code != 200 || !strings.HasPrefix(css.Header().Get("Content-Type"), "text/css") {
		t.Errorf("css: %d %q", css.Code, css.Header().Get("Content-Type"))
	}
}

// A browser sends "Origin: null" with a form POST when the page that holds the
// form says Referrer-Policy: no-referrer, so every save was refused; the
// policy must keep the Origin on same-origin requests.
func TestFormPagesKeepTheOriginForTheirPost(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	for _, path := range []string{"/", "/announcements/new"} {
		if got := s.do(req{path: path}).Header().Get("Referrer-Policy"); got != "same-origin" {
			t.Errorf("%s: Referrer-Policy = %q, want same-origin", path, got)
		}
	}
}

// A refused request says why in the server log (never in the answer, never
// the token), so a refusal in production can be told apart.
func TestRefusalsAreLoggedWithTheirReason(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	cases := map[string]req{
		"token":  {path: "/", noToken: true},
		"origin": {method: "POST", path: "/announcements", form: goodForm(s.token("/announcements/new")), headers: map[string]string{"Origin": "null"}},
		"csrf":   {method: "POST", path: "/announcements", form: goodForm("bad")},
	}
	for reason, r := range cases {
		s.logs.Reset()
		if rec := s.do(r); rec.Code != 403 || strings.TrimSpace(rec.Body.String()) != "Forbidden" {
			t.Fatalf("%s: %d %q", reason, rec.Code, rec.Body)
		}
		if out := s.logs.String(); !strings.Contains(out, "admin request refused") || !strings.Contains(out, "reason="+reason) {
			t.Errorf("%s: log = %q", reason, out)
		}
	}
}

// Cloudflare's email obfuscation rewrites addresses in HTML into a link that
// a script (blocked by our CSP) decodes; the email_off markers keep the
// signed-in address readable. html/template drops comments written in the
// template, so the markers must reach the page.
func TestSignedInEmailIsOutsideEmailObfuscation(t *testing.T) {
	s := newSite(t, storetest.NewFake())
	body := s.do(req{path: "/"}).Body.String()
	if !strings.Contains(body, "<!--email_off-->maintainer@example.com<!--/email_off-->") {
		t.Errorf("body lacks the email_off markers around the email:\n%s", body)
	}
}
