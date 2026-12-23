// Package admin is the announcements backoffice (D53, S4): server-rendered
// pages behind Cloudflare Access, on a host of their own. There are no users
// or passwords here; every request must carry an Access token the server
// verifies itself.
package admin

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"html/template"
	"log/slog"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
	_ "time/tzdata" // the distroless image has no zone database

	"blackholecast/server/internal/access"
	"blackholecast/server/internal/store"
)

// Config wires the backoffice.
type Config struct {
	Host       string // the admin host, as in Settings.Host
	Verifier   *access.Verifier
	Store      store.AnnouncementStore
	Invalidate func() // drops the GET /v1/announcements cache of this process after a write
	// MinBuilds enables the minimum app build page (nil: no page and no link);
	// InvalidateMinBuilds drops the API's minimum build cache of this process
	// after a change.
	MinBuilds           store.MinBuildStore
	InvalidateMinBuilds func()
	// Shares enables the shares page, where a share link is taken down by its
	// code (nil: no page and no link).
	Shares store.ShareStore
	// LoginMail enables the login mail page, where the global daily cap on
	// login code emails is shown and set (nil: no page and no link).
	LoginMail store.LoginMailStore
	Now       func() time.Time // default time.Now
	Logger    *slog.Logger     // receives the audit lines; default slog.Default()
	Timeout   time.Duration    // deadline of each request, so a stuck store call frees its connection; default 5 s
}

const (
	zoneName   = "Europe/Madrid"
	formLayout = "2006-01-02T15:04" // <input type="datetime-local">
	maxForm    = 64 << 10
)

type server struct {
	host          string
	verifier      *access.Verifier
	st            store.AnnouncementStore
	invalidate    func()
	mb            store.MinBuildStore
	invalidateMin func()
	sh            store.ShareStore
	lm            store.LoginMailStore
	tpl           *template.Template
	now           func() time.Time
	log           *slog.Logger
	zone          *time.Location
	csrfKey       []byte
	timeout       time.Duration
}

// New returns the backoffice handler. It never serves anything without a
// valid Access token, and answers only the pages below.
func New(c Config) (http.Handler, error) {
	if c.Host == "" || c.Verifier == nil || c.Store == nil {
		return nil, errors.New("admin: host, verifier and store are required")
	}
	zone, err := time.LoadLocation(zoneName)
	if err != nil {
		return nil, err
	}
	s := &server{host: normalizeHost(c.Host), verifier: c.Verifier, st: c.Store, invalidate: c.Invalidate,
		now: c.Now, log: c.Logger, zone: zone, csrfKey: make([]byte, 32)}
	if s.now == nil {
		s.now = time.Now
	}
	if s.log == nil {
		s.log = slog.Default()
	}
	s.timeout = c.Timeout
	if s.timeout <= 0 {
		s.timeout = 5 * time.Second
	}
	if s.invalidate == nil {
		s.invalidate = func() {}
	}
	s.mb, s.invalidateMin = c.MinBuilds, c.InvalidateMinBuilds
	s.sh = c.Shares
	s.lm = c.LoginMail
	if s.invalidateMin == nil {
		s.invalidateMin = func() {}
	}
	if _, err := rand.Read(s.csrfKey); err != nil {
		return nil, err
	}
	tpl, err := templates.Clone()
	if err != nil {
		return nil, err
	}
	s.tpl = tpl.Funcs(template.FuncMap{"nav": s.navFunc()})
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", s.guard(s.list))
	mux.HandleFunc("GET /admin.css", s.guard(s.css))
	mux.HandleFunc("GET /announcements/new", s.guard(s.newForm))
	mux.HandleFunc("POST /announcements", s.guard(s.create))
	mux.HandleFunc("GET /announcements/{id}/edit", s.guard(s.editForm))
	mux.HandleFunc("POST /announcements/{id}", s.guard(s.update))
	mux.HandleFunc("GET /announcements/{id}/delete", s.guard(s.confirmDelete))
	mux.HandleFunc("POST /announcements/{id}/delete", s.guard(s.remove))
	if s.mb != nil {
		mux.HandleFunc("GET /min-build", s.guard(s.minBuild))
		mux.HandleFunc("POST /min-build", s.guard(s.setMinBuild))
	}
	if s.sh != nil {
		mux.HandleFunc("GET /shares", s.guard(s.shares))
		mux.HandleFunc("GET /shares/takedown", s.guard(s.confirmTakedown))
		mux.HandleFunc("POST /shares/takedown", s.guard(s.takeDown))
		mux.HandleFunc("POST /shares/cap", s.guard(s.setCap))
	}
	if s.lm != nil {
		mux.HandleFunc("GET /login-mail", s.guard(s.loginMail))
		mux.HandleFunc("POST /login-mail/cap", s.guard(s.setLoginMailCap))
	}
	// Authentication comes before routing: a request without a valid token
	// gets the same 403 whatever the path or method.
	return s.secure(s.contain(s.authenticate(mux))), nil
}

type ctxKey struct{}

// secure sets the headers every response of the backoffice carries.
func (s *server) secure(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Security-Policy", "default-src 'none'; style-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
		h.Set("Cache-Control", "no-store")
		// same-origin, not no-referrer: with no-referrer a browser sends
		// "Origin: null" with the form POST, which the write guard refuses.
		h.Set("Referrer-Policy", "same-origin")
		h.Set("X-Content-Type-Options", "nosniff")
		next.ServeHTTP(w, r)
	})
}

// contain gives every request a deadline (store calls use its context) and
// turns a panic into the fixed 500, so one admin request cannot hold a pool
// connection for long or take the process's API down with it.
func (s *server) contain(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), s.timeout)
		defer cancel()
		defer func() {
			if recover() != nil {
				s.log.Error("admin handler panicked")
				http.Error(w, "Something went wrong. Try again.", http.StatusInternalServerError)
			}
		}()
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

// authenticate verifies the Access token of every request. The Cloudflare
// cookie is not read, and a failure says nothing about why.
func (s *server) authenticate(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id, err := s.verifier.Verify(r.Context(), r.Header.Get("Cf-Access-Jwt-Assertion"))
		if err != nil {
			s.refuse(w, "token")
			return
		}
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), ctxKey{}, id)))
	})
}

// refuse answers 403 with no detail and logs which check refused the request
// (never the token or the form), so a refusal can be diagnosed.
func (s *server) refuse(w http.ResponseWriter, reason string) {
	s.log.Warn("admin request refused", "reason", reason)
	http.Error(w, "Forbidden", http.StatusForbidden)
}

func identity(r *http.Request) access.Identity {
	id, _ := r.Context().Value(ctxKey{}).(access.Identity)
	return id
}

// csrfToken is the per-session proof: an HMAC of the Access identity and of
// the login (the token's iat) with a key that lives in this process. A form
// from before a restart, or from before Access renewed the login, is refused
// and has to be loaded again.
func (s *server) csrfToken(id access.Identity) string {
	m := hmac.New(sha256.New, s.csrfKey)
	m.Write([]byte(id.Subject + "\x00" + strings.ToLower(id.Email) + "\x00" + strconv.FormatInt(id.IssuedAt, 10)))
	return hex.EncodeToString(m.Sum(nil))
}

// guard wraps the handlers that write: POST only reaches them with the
// admin host as Origin, no cross-site Fetch Metadata and the session token.
func (s *server) guard(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost {
			if r.Header.Get("Origin") != "https://"+s.host {
				s.refuse(w, "origin")
				return
			}
			if site := r.Header.Get("Sec-Fetch-Site"); site != "" && site != "same-origin" {
				s.refuse(w, "fetch-site")
				return
			}
			r.Body = http.MaxBytesReader(w, r.Body, maxForm)
			if err := r.ParseForm(); err != nil {
				http.Error(w, "Bad request", http.StatusBadRequest)
				return
			}
			if !hmac.Equal([]byte(r.PostForm.Get("csrf")), []byte(s.csrfToken(identity(r)))) {
				s.refuse(w, "csrf")
				return
			}
		}
		h(w, r)
	}
}

func (s *server) css(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/css; charset=utf-8")
	w.Write([]byte(stylesheet))
}

// ---- views ----

type row struct {
	ID, Kind, Title, Starts, Ends string
	Critical                      bool
}

type listPage struct {
	Email                     string
	Current, Scheduled, Ended []row
}

// formValues is a form as typed, so a refused one can be shown again.
type formValues struct {
	ID, Kind, StartsAt, EndsAt                        string
	Critical                                          bool
	TitleEN, BodyEN, TitleES, BodyES, TitleCA, BodyCA string
	Link, MinBuild, MaxBuild, Languages               string
	Platforms                                         map[string]bool
}

type formPage struct {
	CSRF, Action, Heading string
	Editing               bool
	Form                  formValues
	Errors                map[string]string
	Kinds, Platforms      []string
	Zone                  string
}

func (s *server) render(w http.ResponseWriter, status int, name string, data any) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	if err := s.tpl.ExecuteTemplate(w, name, data); err != nil {
		s.log.Error("admin page failed to render", "page", name)
	}
}

// fail answers a store failure with a fixed page; the error (which may carry
// a connection string) is never shown or logged.
func (s *server) fail(w http.ResponseWriter, op string) {
	s.log.Error("admin store call failed", "op", op)
	http.Error(w, "Something went wrong. Try again.", http.StatusInternalServerError)
}

func (s *server) list(w http.ResponseWriter, r *http.Request) {
	all, err := s.st.ListAnnouncements(r.Context())
	if err != nil {
		s.fail(w, "list")
		return
	}
	now := s.now()
	p := listPage{Email: identity(r).Email}
	for _, a := range all {
		x := row{ID: a.ID, Kind: a.Kind, Critical: a.Critical, Title: a.Texts.EN.Title,
			Starts: a.StartsAt.In(s.zone).Format("2006-01-02 15:04"), Ends: a.EndsAt.In(s.zone).Format("2006-01-02 15:04")}
		switch {
		case !a.EndsAt.After(now):
			p.Ended = append(p.Ended, x)
		case a.StartsAt.After(now):
			p.Scheduled = append(p.Scheduled, x)
		default:
			p.Current = append(p.Current, x)
		}
	}
	s.render(w, http.StatusOK, "list", p)
}

func (s *server) page(r *http.Request, editing bool, f formValues, errs map[string]string) formPage {
	p := formPage{CSRF: s.csrfToken(identity(r)), Editing: editing, Form: f, Errors: errs,
		Kinds: store.AnnouncementKinds, Platforms: store.AnnouncementPlatforms, Zone: zoneName,
		Action: "/announcements", Heading: "New announcement"}
	if editing {
		p.Action = "/announcements/" + url.PathEscape(f.ID)
		p.Heading = "Edit announcement"
	}
	return p
}

func (s *server) newForm(w http.ResponseWriter, r *http.Request) {
	f := formValues{Kind: "info", StartsAt: s.now().In(s.zone).Format(formLayout), Platforms: map[string]bool{}}
	s.render(w, http.StatusOK, "form", s.page(r, false, f, nil))
}

func (s *server) editForm(w http.ResponseWriter, r *http.Request) {
	a, ok := s.load(w, r)
	if !ok {
		return
	}
	s.render(w, http.StatusOK, "form", s.page(r, true, s.valuesOf(a), nil))
}

// load reads the announcement of the path; it answers 404 or 500 itself.
func (s *server) load(w http.ResponseWriter, r *http.Request) (store.Announcement, bool) {
	a, err := s.st.GetAnnouncement(r.Context(), r.PathValue("id"))
	switch {
	case errors.Is(err, store.ErrNotFound):
		http.NotFound(w, r)
	case err != nil:
		s.fail(w, "get")
	default:
		return a, true
	}
	return store.Announcement{}, false
}

func (s *server) valuesOf(a store.Announcement) formValues {
	f := formValues{ID: a.ID, Kind: a.Kind, Critical: a.Critical,
		StartsAt: a.StartsAt.In(s.zone).Format(formLayout), EndsAt: a.EndsAt.In(s.zone).Format(formLayout),
		TitleEN: a.Texts.EN.Title, BodyEN: a.Texts.EN.Body,
		Languages: strings.Join(a.Languages, ", "), Platforms: map[string]bool{}}
	if a.Texts.ES != nil {
		f.TitleES, f.BodyES = a.Texts.ES.Title, a.Texts.ES.Body
	}
	if a.Texts.CA != nil {
		f.TitleCA, f.BodyCA = a.Texts.CA.Title, a.Texts.CA.Body
	}
	if a.Link != nil {
		f.Link = *a.Link
	}
	if a.MinBuild != nil {
		f.MinBuild = strconv.Itoa(*a.MinBuild)
	}
	if a.MaxBuild != nil {
		f.MaxBuild = strconv.Itoa(*a.MaxBuild)
	}
	for _, p := range a.Platforms {
		f.Platforms[p] = true
	}
	return f
}

// parse turns the posted form into an announcement. Problems with how a value
// was typed are returned by form field name; the store's Validate speaks for
// the rest.
func (s *server) parse(r *http.Request, id string) (store.Announcement, formValues, map[string]string) {
	v := func(k string) string { return strings.TrimSpace(r.PostForm.Get(k)) }
	f := formValues{ID: id, Kind: v("kind"), StartsAt: v("starts_at"), EndsAt: v("ends_at"), Critical: r.PostForm.Get("critical") != "",
		TitleEN: v("title_en"), BodyEN: v("body_en"), TitleES: v("title_es"), BodyES: v("body_es"), TitleCA: v("title_ca"), BodyCA: v("body_ca"),
		Link: v("link"), MinBuild: v("min_build"), MaxBuild: v("max_build"), Languages: v("languages"), Platforms: map[string]bool{}}
	errs := map[string]string{}
	a := store.Announcement{ID: id, Kind: f.Kind, Critical: f.Critical, Texts: store.Texts{EN: store.Text{Title: f.TitleEN, Body: f.BodyEN}}}
	when := func(field, val string) time.Time {
		if val == "" {
			errs[field] = "is required"
			return time.Time{}
		}
		t, err := time.ParseInLocation(formLayout, val, s.zone)
		if err != nil {
			errs[field] = "must be a date and time like 2026-12-20T10:00 (" + zoneName + ")"
		}
		return t.UTC()
	}
	a.StartsAt = when("starts_at", f.StartsAt)
	a.EndsAt = when("ends_at", f.EndsAt)
	if f.TitleES != "" || f.BodyES != "" {
		a.Texts.ES = &store.Text{Title: f.TitleES, Body: f.BodyES}
	}
	if f.TitleCA != "" || f.BodyCA != "" {
		a.Texts.CA = &store.Text{Title: f.TitleCA, Body: f.BodyCA}
	}
	if f.Link != "" {
		a.Link = &f.Link
	}
	for _, p := range r.PostForm["platforms"] {
		f.Platforms[p] = true
		a.Platforms = append(a.Platforms, p)
	}
	build := func(field, val string) *int {
		if val == "" {
			return nil
		}
		n, err := strconv.Atoi(val)
		if err != nil {
			errs[field] = "must be a whole number"
			return nil
		}
		return &n
	}
	a.MinBuild = build("min_build", f.MinBuild)
	a.MaxBuild = build("max_build", f.MaxBuild)
	for _, l := range strings.Split(f.Languages, ",") {
		if l = strings.TrimSpace(l); l != "" {
			a.Languages = append(a.Languages, l)
		}
	}
	return a, f, errs
}

// fieldOf maps a store.ValidationError field to the name of the form field.
var fieldOf = map[string]string{
	"id": "id", "kind": "kind", "startsAt": "starts_at", "endsAt": "ends_at",
	"texts.en.title": "title_en", "texts.en.body": "body_en",
	"texts.es.title": "title_es", "texts.es.body": "body_es",
	"texts.ca.title": "title_ca", "texts.ca.body": "body_ca",
	"link": "link", "platforms": "platforms", "minBuild": "min_build", "maxBuild": "max_build", "languages": "languages",
}

// save validates and writes with write; on a refusal it shows the form again
// (422) with the typed values, on success it audits, drops the cache and goes
// back to the list. It reports whether a write happened.
func (s *server) save(w http.ResponseWriter, r *http.Request, id string, editing bool, action string,
	write func(context.Context, store.Announcement, time.Time) error) {
	a, f, errs := s.parse(r, id)
	if len(errs) == 0 {
		if err := a.Validate(); err != nil {
			var ve *store.ValidationError
			if !errors.As(err, &ve) {
				s.fail(w, action)
				return
			}
			field := fieldOf[ve.Field]
			if field == "" {
				field = "id"
			}
			errs[field] = ve.Reason
		}
	}
	if len(errs) == 0 {
		err := write(r.Context(), a, s.now())
		switch {
		case err == nil:
			s.log.Info("announcement "+action, "publisher", identity(r).Email, "id", id)
			s.invalidate()
			http.Redirect(w, r, "/", http.StatusSeeOther)
			return
		case errors.Is(err, store.ErrAlreadyExists):
			errs["id"] = "is already used by another announcement"
		case errors.Is(err, store.ErrNotFound):
			http.NotFound(w, r)
			return
		default:
			s.fail(w, action)
			return
		}
	}
	s.render(w, http.StatusUnprocessableEntity, "form", s.page(r, editing, f, errs))
}

func (s *server) create(w http.ResponseWriter, r *http.Request) {
	s.save(w, r, strings.TrimSpace(r.PostForm.Get("id")), false, "created", s.st.CreateAnnouncement)
}

func (s *server) update(w http.ResponseWriter, r *http.Request) {
	s.save(w, r, r.PathValue("id"), true, "updated", s.st.UpdateAnnouncement)
}

type confirmPage struct {
	CSRF, ID, Title string
}

func (s *server) confirmDelete(w http.ResponseWriter, r *http.Request) {
	a, ok := s.load(w, r)
	if !ok {
		return
	}
	s.render(w, http.StatusOK, "confirm", confirmPage{CSRF: s.csrfToken(identity(r)), ID: a.ID, Title: a.Texts.EN.Title})
}

func (s *server) remove(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	switch err := s.st.DeleteAnnouncement(r.Context(), id); {
	case errors.Is(err, store.ErrNotFound):
		http.NotFound(w, r)
	case err != nil:
		s.fail(w, "deleted")
	default:
		s.log.Info("announcement deleted", "publisher", identity(r).Email, "id", id)
		s.invalidate()
		http.Redirect(w, r, "/", http.StatusSeeOther)
	}
}

// emailOff and emailOn wrap the signed-in address in Cloudflare's
// email_off markers; html/template drops comments written in the template
// itself, so they are inserted as trusted HTML.
//
// nav is a placeholder here: every server clones the templates with the nav of
// the pages it has (see navFunc), so a page that is off has no link.
var templates = template.Must(template.New("admin").Funcs(template.FuncMap{
	"emailOff": func() template.HTML { return "<!--email_off-->" },
	"emailOn":  func() template.HTML { return "<!--/email_off-->" },
	"nav":      func() template.HTML { return "" },
}).Parse(pageTemplates))

// navFunc is the navigation shown on every page (S12 of
// odd/tasks/launch-fixes.md): a link per section this server has. The labels and
// paths are constants, so the HTML is trusted.
func (s *server) navFunc() func() template.HTML {
	links := []struct{ href, label string }{{"/", "Announcements"}}
	if s.sh != nil {
		links = append(links, struct{ href, label string }{"/shares", "Shares"})
	}
	if s.mb != nil {
		links = append(links, struct{ href, label string }{"/min-build", "Minimum app build"})
	}
	if s.lm != nil {
		links = append(links, struct{ href, label string }{"/login-mail", "Login emails"})
	}
	var b strings.Builder
	b.WriteString(`<nav aria-label="Backoffice">`)
	for i, l := range links {
		if i > 0 {
			b.WriteString(" ")
		}
		b.WriteString(`<a href="` + l.href + `">` + l.label + `</a>`)
	}
	b.WriteString("</nav>")
	html := template.HTML(b.String())
	return func() template.HTML { return html }
}
