package httpapi

import (
	"bytes"
	"crypto/sha256"
	"embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"html/template"
	"math"
	"net/http"
	"regexp"
	"strconv"
	"strings"

	"blackholecast/server/internal/store"
)

// The share host (S5, S6): the pages behind own share links. Server-rendered
// HTML with Open Graph and Twitter card meta, no JavaScript, no cookies and no
// request to a third party: the cover is served by the share host itself. It
// logs nothing per visit (no address, no user agent, no code); only a failed
// store read leaves one fixed line, like every other route.

// siteURL is where "Get the app" goes, per language (the localized landing of
// the website).
var siteURL = map[string]string{"en": "https://blackholecast.com/", "es": "https://blackholecast.com/es/", "ca": "https://blackholecast.com/ca/"}

// WithAppleApp sets the app the apple-app-site-association file points to:
// the Apple team id (10 upper-case letters and digits) and the bundle id.
// Without it the file answers 404.
func WithAppleApp(teamID, bundleID string) (Option, error) {
	if !appleTeamID.MatchString(teamID) {
		return nil, errors.New("apple team id must be 10 upper-case letters and digits")
	}
	if !androidPackage.MatchString(bundleID) {
		return nil, errors.New("apple bundle id must be a dotted lower-case identifier")
	}
	return func(c *config) { c.appleAppID = teamID + "." + bundleID }, nil
}

// WithAndroidApp sets the app assetlinks.json points to: the package name and
// the SHA-256 fingerprints of the signing certificates (upload key and Play
// App Signing key), as colon-separated hex bytes. Without it the file answers
// 404.
func WithAndroidApp(pkg string, sha256 []string) (Option, error) {
	if !androidPackage.MatchString(pkg) {
		return nil, errors.New("android package must be a dotted lower-case identifier")
	}
	if len(sha256) == 0 {
		return nil, errors.New("at least one SHA-256 certificate fingerprint is needed")
	}
	prints := make([]string, 0, len(sha256))
	for _, f := range sha256 {
		if !certFingerprint.MatchString(f) {
			return nil, errors.New("a certificate fingerprint must be 32 colon-separated hex bytes")
		}
		prints = append(prints, strings.ToUpper(f))
	}
	return func(c *config) { c.androidPkg, c.androidPrints = pkg, prints }, nil
}

var (
	appleTeamID     = regexp.MustCompile(`^[A-Z0-9]{10}$`)
	androidPackage  = regexp.MustCompile(`^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$`)
	certFingerprint = regexp.MustCompile(`^([0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}$`)
	shareMinute     = regexp.MustCompile(`^[0-9]{1,6}$`)
)

type shareSite struct {
	cfg    config
	limit  *rateLimiter
	image  *http.Client
	covers *flightCache[*coverImage] // nil value: no usable cover
	decode chan struct{}
}

// NewShareHandler returns the handler of the share host: the page of a link
// (GET /{code}), its public record (GET /{code}.json), its cover (GET /{code}/cover), the stylesheet and the two
// app-association files. Any other path is a 404 page. It takes the same
// options as NewHandler; the caller sends only the share host's requests to
// it.
func NewShareHandler(opts ...Option) http.Handler {
	cfg := newConfig(opts)
	s := &shareSite{
		cfg:    cfg,
		limit:  newRateLimiter(cfg.shareLimits.View, cfg.shareLimits.ViewWindow, cfg.now),
		image:  cfg.shareImage,
		decode: make(chan struct{}, coverDecoders),
	}
	if s.image == nil {
		s.image = newShareImageClient()
	}
	s.covers = newFlightCache[*coverImage]("share-cover", min(cfg.cacheSize, maxShareCovers), cfg.now, newLabeledFetchGuard(cfg, "share"))
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", s.limited(s.serveRoot))
	mux.HandleFunc("GET /static/share.css", s.serveCSS)
	mux.HandleFunc("GET /static/fonts/{name}", s.serveFont)
	mux.HandleFunc("GET /.well-known/apple-app-site-association", s.serveAASA)
	mux.HandleFunc("GET /.well-known/assetlinks.json", s.serveAssetLinks)
	mux.HandleFunc("GET /{code}/cover", s.limited(s.serveCover))
	mux.HandleFunc("GET /{code}", s.limited(s.servePage))
	mux.HandleFunc("/", s.limited(s.serveNotFound))
	var h http.Handler = mux
	if cfg.stats != nil {
		h = cfg.stats.WrapShareHost(h)
	}
	return h
}

// limited applies the per-IP view budget. The refusal is a page too, so a
// person behind a busy address still sees "Get the app".
func (s *shareSite) limited(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if ok, retry := s.limit.allow(clientIP(r, s.cfg.trustCFIP)); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
			s.errorPage(w, r, http.StatusTooManyRequests)
			return
		}
		next(w, r)
	}
}

// How a refusal of record is written: a page, a JSON error, or a bare status.
const (
	asPage = iota
	asJSON
	asBare
)

// record loads the record of the request's code. When there is none (or the
// code is malformed, which never reaches the store) it has already answered:
// the 404 page for asPage, a bare 404 otherwise; a code that was taken down
// answers 410 (the page, the share_removed JSON error, or a bare 410).
func (s *shareSite) record(w http.ResponseWriter, r *http.Request, code string, as int) (store.Share, bool) {
	fail := func(status int) (store.Share, bool) {
		switch {
		case status == http.StatusGone && as == asJSON:
			w.Header().Set("Cache-Control", "no-store")
			writeError(w, status, "share_removed", "this share link was removed")
		case status == http.StatusGone && as == asBare:
			w.Header().Set("Cache-Control", "no-store")
			http.Error(w, "gone", status)
		case as == asPage:
			s.errorPage(w, r, status)
		case status == http.StatusNotFound:
			http.NotFound(w, r)
		default:
			http.Error(w, "temporarily unavailable", status)
		}
		return store.Share{}, false
	}
	if s.cfg.shares == nil || s.cfg.shareHost == "" {
		return fail(http.StatusNotFound)
	}
	if !shareCode.MatchString(code) {
		return fail(http.StatusNotFound)
	}
	rec, err := s.cfg.shares.GetShare(r.Context(), code)
	switch {
	case errors.Is(err, store.ErrNotFound):
		return fail(http.StatusNotFound)
	case errors.Is(err, store.ErrShareGone):
		return fail(http.StatusGone)
	case err != nil:
		if r.Context().Err() != nil {
			return store.Share{}, false
		}
		s.cfg.stats.StoreError("get share")
		s.cfg.logger.Error("store operation failed", "op", "get share")
		return fail(http.StatusServiceUnavailable)
	}
	return rec, true
}

// ---- language ----

// shareLang picks en, es or ca from Accept-Language: the highest q among them,
// the first listed on a tie, English when none (or the header is absurdly
// long or malformed).
func shareLang(header string) string {
	if header == "" || len(header) > 1024 {
		return "en"
	}
	best, bestQ := "en", 0.0
	for i, part := range strings.Split(header, ",") {
		if i >= 20 {
			break
		}
		tag, params, _ := strings.Cut(strings.TrimSpace(part), ";")
		lang, _, _ := strings.Cut(strings.ToLower(strings.TrimSpace(tag)), "-")
		if lang != "en" && lang != "es" && lang != "ca" {
			continue
		}
		q := 1.0
		if p := strings.TrimSpace(params); p != "" {
			v, ok := strings.CutPrefix(strings.ToLower(p), "q=")
			f, err := strconv.ParseFloat(strings.TrimSpace(v), 64)
			if !ok || err != nil {
				continue
			}
			q = f
		}
		if q > bestQ {
			best, bestQ = lang, q
		}
	}
	return best
}

// shareStrings are the texts of the pages in one language.
type shareStrings struct {
	Open, GetApp, Hint                              string
	KindEpisode, KindPodcast, KindRadio             string
	FallbackEpisode, FallbackPodcast, FallbackRadio string
	From                                            string // before the podcast name of an episode
	OnAir                                           string // the pill of a radio station
	Since                                           string // "From 12:30": %s is the minute of the link
	Start                                           string // label of the seek bar of an episode from its start
	NotFoundTitle, NotFoundText                     string
	GoneTitle, GoneText                             string
	BusyTitle, BusyText                             string
}

var shareText = map[string]shareStrings{
	"en": {
		Open: "Open in BlackholeCast", GetApp: "Get the app",
		Hint:        "If you have BlackholeCast, the button opens it. If not, get the app first.",
		KindEpisode: "Episode", KindPodcast: "Podcast", KindRadio: "Radio station",
		FallbackEpisode: "An episode shared with BlackholeCast", FallbackPodcast: "A podcast shared with BlackholeCast", FallbackRadio: "A radio station shared with BlackholeCast",
		From: "from", OnAir: "On air", Since: "From %s", Start: "Start of the episode",
		NotFoundTitle: "Link not found", NotFoundText: "This link does not exist or is no longer available.",
		GoneTitle: "Link removed", GoneText: "This link was removed and is no longer available.",
		BusyTitle: "Please try again", BusyText: "This page is not available right now. Try again in a moment.",
	},
	"es": {
		Open: "Abrir en BlackholeCast", GetApp: "Descargar la app",
		Hint:        "Si tienes BlackholeCast, el botón la abre. Si no, descarga primero la app.",
		KindEpisode: "Episodio", KindPodcast: "Podcast", KindRadio: "Emisora de radio",
		FallbackEpisode: "Un episodio compartido con BlackholeCast", FallbackPodcast: "Un podcast compartido con BlackholeCast", FallbackRadio: "Una emisora de radio compartida con BlackholeCast",
		From: "de", OnAir: "En directo", Since: "Desde el %s", Start: "Inicio del episodio",
		NotFoundTitle: "Enlace no encontrado", NotFoundText: "Este enlace no existe o ya no está disponible.",
		GoneTitle: "Enlace retirado", GoneText: "Este enlace se ha retirado y ya no está disponible.",
		BusyTitle: "Inténtalo de nuevo", BusyText: "Esta página no está disponible ahora mismo. Inténtalo de nuevo en un momento.",
	},
	"ca": {
		Open: "Obre a BlackholeCast", GetApp: "Descarrega l'app",
		Hint:        "Si tens BlackholeCast, el botó l'obre. Si no, descarrega primer l'app.",
		KindEpisode: "Episodi", KindPodcast: "Podcast", KindRadio: "Emissora de ràdio",
		FallbackEpisode: "Un episodi compartit amb BlackholeCast", FallbackPodcast: "Un podcast compartit amb BlackholeCast", FallbackRadio: "Una emissora de ràdio compartida amb BlackholeCast",
		From: "de", OnAir: "En directe", Since: "Des del %s", Start: "Inici de l'episodi",
		NotFoundTitle: "Enllaç no trobat", NotFoundText: "Aquest enllaç no existeix o ja no està disponible.",
		GoneTitle: "Enllaç retirat", GoneText: "Aquest enllaç s'ha retirat i ja no està disponible.",
		BusyTitle: "Torna-ho a provar", BusyText: "Aquesta pàgina no està disponible ara mateix. Torna-ho a provar d'aquí a un moment.",
	},
}

// ---- pages ----

//go:embed share.css
var shareCSS []byte

// shareCSSVersion is a short digest of share.css that the page adds to the
// stylesheet URL (/static/share.css?v=…): the stylesheet is cached for a
// day by browsers and by the CDN in front of the server, so a deploy that
// changes it must change the URL, or pages render with the old styles.
var shareCSSVersion = func() string {
	sum := sha256.Sum256(shareCSS)
	return hex.EncodeToString(sum[:6])
}()

// CSSVersion is shareCSSVersion for the page template.
func (pageData) CSSVersion() string { return shareCSSVersion }

// The self-hosted fonts (Space Grotesk, SIL Open Font License 1.1, with its
// licence text), served under /static/fonts/: the page loads nothing from
// another host.
//
//go:embed fonts/SpaceGrotesk-Medium.woff2 fonts/SpaceGrotesk-Bold.woff2 fonts/OFL.txt
var shareFonts embed.FS

// shareFontTypes are the files /static/fonts/{name} serves, and their types.
var shareFontTypes = map[string]string{
	"SpaceGrotesk-Medium.woff2": "font/woff2",
	"SpaceGrotesk-Bold.woff2":   "font/woff2",
	"OFL.txt":                   "text/plain; charset=utf-8",
}

type pageData struct {
	Lang, Code string
	S          shareStrings
	Landing    string
	// the item page
	Title, Description, Kind, PodcastTitle string
	URL, Image                             string // absolute
	// Class is the state of the page (episode, podcast or radio) and Tint the
	// colour bucket of its glow: one of the palettes of share.css.
	Class string
	Tint  int
	// Since is "From 12:30" for an episode link at a minute.
	Since string
	// Ring is the orbit ring around the cover; Seek the bar under an episode
	// whose length is known (nil otherwise).
	Ring *ringData
	Seek *seekData
	// AppURL is the `blackholecast://share/<code>` link (plus `?t=`) the "Open"
	// button uses (the page's own https URL is same-site, which no platform
	// hands to the app): html/template
	// only lets http, https and mailto through a plain string, and the code and
	// the minute are validated characters (letters, digits).
	AppURL template.URL
	// the error page
	Heading, Text string
	NotFound      bool
}

func (d pageData) IsRadio() bool { return d.Class == "radio" }

// ringData is the SVG of the orbit ring, computed here because the CSP allows
// no inline script or style: Mode is arc (an episode at a minute of a known
// length: the amber arc, the satellite and the minute tag), still (an episode
// otherwise: the track and the satellite on top), dash (a podcast: dotted ring
// and a slowly orbiting satellite) or pulse (a radio station: broadcast pulses).
type ringData struct {
	Mode                     string
	Dash                     string // stroke-dasharray of the arc, in percent of the circle
	SatX, SatY               string
	TagLabel                 string
	TagW, TagRectX, TagTextX string
}

// seekData is the bar of an episode with a known length.
type seekData struct {
	From, Total, Label string
	Value, Max         int
}

// clock formats seconds as m:ss, or h:mm:ss from one hour.
func clock(seconds int) string {
	if seconds >= 3600 {
		return fmt.Sprintf("%d:%02d:%02d", seconds/3600, seconds%3600/60, seconds%60)
	}
	return fmt.Sprintf("%d:%02d", seconds/60, seconds%60)
}

// arcRing is the ring of an episode link at minute t of a length of duration
// seconds (both positive): the arc and the satellite sit at t/duration of the
// circle, clockwise from the top, and the tag names the minute on the outer
// side of the satellite. A minute past the end counts as the end.
func arcRing(t, duration int) *ringData {
	f := math.Min(float64(t)/float64(duration), 1)
	angle := -math.Pi/2 + 2*math.Pi*f
	x, y := 50+46*math.Cos(angle), 50+46*math.Sin(angle)
	label := clock(t)
	w := 22.0
	if len(label) > 5 {
		w = 30
	}
	r := &ringData{Mode: "arc", Dash: fmt.Sprintf("%.2f 100", f*100), SatX: fmt.Sprintf("%.1f", x), SatY: fmt.Sprintf("%.1f", y), TagLabel: label, TagW: fmt.Sprint(w)}
	if x >= 50 { // the tag goes beside the satellite, away from the cover
		r.TagRectX, r.TagTextX = "6", fmt.Sprint(6+w/2)
	} else {
		r.TagRectX, r.TagTextX = fmt.Sprint(-6-w), fmt.Sprint(-6-w/2)
	}
	return r
}

var sharePage = template.Must(template.New("page").Parse(sharePageHTML))

//go:embed share_page.html
var sharePageHTML string

// DescriptionShown is the description the visitor reads: the record's own,
// never the generic fallback that only the preview meta uses.
func (d pageData) DescriptionShown() string {
	if d.Heading == "" && d.Description != "" && d.Description != d.fallback() {
		return d.Description
	}
	return ""
}

func (d pageData) fallback() string {
	switch d.Kind {
	case d.S.KindEpisode:
		return d.S.FallbackEpisode
	case d.S.KindPodcast:
		return d.S.FallbackPodcast
	}
	return d.S.FallbackRadio
}

// secureHeaders are on every page: nothing but this host's own stylesheet,
// fonts and covers may load, nothing may frame the page, and no referrer leaves it.
func secureHeaders(w http.ResponseWriter) {
	h := w.Header()
	h.Set("Content-Security-Policy", "default-src 'none'; img-src 'self'; style-src 'self'; font-src 'self'; form-action 'none'; frame-ancestors 'none'; base-uri 'none'")
	h.Set("Referrer-Policy", "no-referrer")
	h.Set("X-Content-Type-Options", "nosniff")
}

func (s *shareSite) render(w http.ResponseWriter, status int, cache string, d pageData) {
	var buf bytes.Buffer
	if err := sharePage.Execute(&buf, d); err != nil { // a template bug: nothing is half-written
		http.Error(w, "internal error", http.StatusInternalServerError)
		return
	}
	secureHeaders(w)
	h := w.Header()
	h.Set("Content-Type", "text/html; charset=utf-8")
	h.Set("Vary", "Accept-Language")
	h.Set("Cache-Control", cache)
	w.WriteHeader(status)
	_, _ = w.Write(buf.Bytes())
}

// errorPage is the page of a refusal (404, 410, 429, 503): the reason and "Get the
// app".
func (s *shareSite) errorPage(w http.ResponseWriter, r *http.Request, status int) {
	lang := shareLang(r.Header.Get("Accept-Language"))
	t := shareText[lang]
	d := pageData{Lang: lang, S: t, Landing: siteURL[lang], NotFound: true, Class: "notfound", Tint: defaultCoverTint(), Heading: t.NotFoundTitle, Text: t.NotFoundText}
	switch status {
	case http.StatusNotFound:
	case http.StatusGone:
		d.Heading, d.Text = t.GoneTitle, t.GoneText
	default:
		d.Heading, d.Text = t.BusyTitle, t.BusyText
	}
	s.render(w, status, "no-store", d)
}

func (s *shareSite) serveNotFound(w http.ResponseWriter, r *http.Request) {
	s.errorPage(w, r, http.StatusNotFound)
}

func (s *shareSite) serveRoot(w http.ResponseWriter, r *http.Request) {
	http.Redirect(w, r, siteURL[shareLang(r.Header.Get("Accept-Language"))], http.StatusFound)
}

func (s *shareSite) serveCSS(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/css; charset=utf-8")
	w.Header().Set("Cache-Control", "public, max-age=86400")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	_, _ = w.Write(shareCSS)
}

func (s *shareSite) serveFont(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	ctype, ok := shareFontTypes[name]
	if !ok {
		s.errorPage(w, r, http.StatusNotFound)
		return
	}
	data, err := shareFonts.ReadFile("fonts/" + name)
	if err != nil {
		http.Error(w, "internal error", http.StatusInternalServerError)
		return
	}
	h := w.Header()
	h.Set("Content-Type", ctype)
	h.Set("Content-Length", strconv.Itoa(len(data)))
	h.Set("Cache-Control", "public, max-age=604800")
	h.Set("X-Content-Type-Options", "nosniff")
	_, _ = w.Write(data)
}

func (s *shareSite) servePage(w http.ResponseWriter, r *http.Request) {
	code := r.PathValue("code")
	if base, ok := strings.CutSuffix(code, ".json"); ok {
		s.serveJSON(w, r, base)
		return
	}
	rec, ok := s.record(w, r, code, asPage)
	if !ok {
		return
	}
	lang := shareLang(r.Header.Get("Accept-Language"))
	t := shareText[lang]
	url := s.cfg.shareURL(rec.Code)
	if m := r.URL.Query()["t"]; len(m) == 1 && rec.Kind == "episode" && shareMinute.MatchString(m[0]) {
		url += "?t=" + m[0] // digits only: nothing else of the query reaches the page
	}
	d := pageData{Lang: lang, Code: rec.Code, S: t, Landing: siteURL[lang], Title: withoutFeedURL(rec.Title, rec.FeedURL), URL: url, Class: rec.Kind, Tint: defaultCoverTint()}
	if rec.Tint != nil {
		d.Tint = *rec.Tint
	}
	d.AppURL = template.URL("blackholecast://share/" + rec.Code + strings.TrimPrefix(url, s.cfg.shareURL(rec.Code)))
	d.Image = s.cfg.shareURL(rec.Code) + "/cover" // always: the route serves the default when the cover is unusable
	switch rec.Kind {
	case "episode":
		d.Kind, d.PodcastTitle, d.Description = t.KindEpisode, withoutFeedURL(rec.PodcastTitle, rec.FeedURL), withoutFeedURL(rec.Description, rec.FeedURL)
		d.Ring = &ringData{Mode: "still"}
		at := 0
		if m := r.URL.Query()["t"]; len(m) == 1 && shareMinute.MatchString(m[0]) {
			at, _ = strconv.Atoi(m[0])
		}
		if at > 0 {
			d.Since = fmt.Sprintf(t.Since, clock(at))
		}
		if dur := rec.DurationSeconds; dur > 0 {
			d.Seek = &seekData{From: clock(at), Total: clock(dur), Label: t.Start, Value: min(at, dur), Max: dur}
			if at > 0 {
				d.Seek.Label = d.Since
				d.Ring = arcRing(at, dur)
			}
		}
	case "podcast":
		d.Kind, d.Description = t.KindPodcast, withoutFeedURL(rec.Description, rec.FeedURL)
		d.Ring = &ringData{Mode: "dash"}
	default:
		d.Kind, d.Description = t.KindRadio, rec.Description
		d.Ring = &ringData{Mode: "pulse"}
	}
	if d.Title == "" {
		d.Title = d.Kind // a title that was only the feed URL: the kind label stands in
	}
	if d.Description == "" {
		d.Description = d.fallback()
	}
	s.render(w, http.StatusOK, "public, max-age=300", d)
}

// serveJSON is the public read of a code for the app (GET /{code}.json): the
// Share schema of GET /v1/shares/{code}, with no app token, under the page
// rate limit and logging nothing per visit.
func (s *shareSite) serveJSON(w http.ResponseWriter, r *http.Request, code string) {
	rec, ok := s.record(w, r, code, asJSON)
	if !ok {
		return
	}
	writeNoStore(w, http.StatusOK, toShareJSON(s.cfg, rec))
}

// ---- app association files ----

func (s *shareSite) serveAASA(w http.ResponseWriter, r *http.Request) {
	if s.cfg.appleAppID == "" {
		http.NotFound(w, r)
		return
	}
	type component struct {
		Path    string `json:"/"`
		Exclude bool   `json:"exclude,omitempty"`
	}
	body := map[string]any{"applinks": map[string]any{"details": []any{map[string]any{
		"appIDs": []string{s.cfg.appleAppID},
		// Covers, the stylesheet and the well-known files are not app links;
		// every other path (a code, with or without ?t=) is.
		"components": []component{{"/.well-known/*", true}, {"/static/*", true}, {"/*/cover", true}, {"/*", false}},
	}}}}
	writeWellKnown(w, body)
}

func (s *shareSite) serveAssetLinks(w http.ResponseWriter, r *http.Request) {
	if s.cfg.androidPkg == "" || len(s.cfg.androidPrints) == 0 {
		http.NotFound(w, r)
		return
	}
	writeWellKnown(w, []any{map[string]any{
		"relation": []string{"delegate_permission/common.handle_all_urls"},
		"target": map[string]any{
			"namespace": "android_app", "package_name": s.cfg.androidPkg, "sha256_cert_fingerprints": s.cfg.androidPrints,
		},
	}})
}

// writeWellKnown answers one of the association files: JSON, no redirect, no
// cookie, cacheable for an hour.
func writeWellKnown(w http.ResponseWriter, v any) {
	b, err := json.Marshal(v)
	if err != nil {
		http.Error(w, "internal error", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "public, max-age=3600")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Length", fmt.Sprint(len(b)))
	_, _ = w.Write(b)
}

// withoutFeedURL is desc with every copy of feedURL removed: the page never
// shows the feed URL (launch fix T11, S8), and a record made before the
// private-feed rule may hold a token in it. The JSON keeps the record as is.
func withoutFeedURL(desc, feedURL string) string {
	if feedURL == "" {
		return desc
	}
	return strings.TrimSpace(strings.ReplaceAll(desc, feedURL, ""))
}
