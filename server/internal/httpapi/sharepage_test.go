package httpapi_test

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"hash/crc32"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

const evilTitle = `<script>alert("x")</script> & "q" 'a'`

func seeded(t *testing.T, shares ...store.Share) *storetest.Fake {
	t.Helper()
	f := storetest.NewFake()
	for _, s := range shares {
		if _, _, err := f.UpsertShare(context.Background(), s, t0); err != nil {
			t.Fatal(err)
		}
	}
	return f
}

func episodeShare() store.Share {
	return store.Share{
		Code: "epiabc234", Kind: "episode", FeedURL: "https://feeds.example.com/show.xml?a=1&b=2", EpisodeGUID: "g1",
		Title: evilTitle, PodcastTitle: "Space <b>Talk</b>", ImageURL: "https://cdn.example.com/cover.jpg",
		Description: "Plain text with <tags> & ampersands.",
	}
}

func podcastShare() store.Share {
	return store.Share{Code: "podabc234", Kind: "podcast", FeedURL: "https://feeds.example.com/show.xml", Title: "Space Talk", ImageURL: "https://cdn.example.com/cover.jpg"}
}

func radioShare() store.Share {
	return store.Share{Code: "radabc234", Kind: "radio", StationID: "curated:rne", Title: "RNE"}
}

// refuseNetwork stands in for the image client in tests that must never reach
// the network.
type refuseNetwork struct{}

func (refuseNetwork) RoundTrip(*http.Request) (*http.Response, error) {
	return nil, errors.New("no network in tests")
}

// tickClock moves one second at every reading, so cache entries have distinct
// ages.
func tickClock() func() time.Time {
	var n atomic.Int64
	return func() time.Time { return t0.Add(time.Duration(n.Add(1)) * time.Second) }
}

func shareSite(s store.ShareStore, opts ...httpapi.Option) http.Handler {
	all := []httpapi.Option{
		httpapi.WithShares(s), httpapi.WithShareHost(shareHost), httpapi.WithClock(tickClock()),
		httpapi.WithShareImageClient(&http.Client{Transport: refuseNetwork{}}),
		httpapi.WithShareLimits(httpapi.ShareLimits{Create: 1000, CreateWindow: time.Hour, View: 1000, ViewWindow: time.Minute}),
	}
	return httpapi.NewShareHandler(append(all, opts...)...)
}

func page(h http.Handler, target, lang string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, target, nil)
	req.Host = shareHost
	if lang != "" {
		req.Header.Set("Accept-Language", lang)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestSharePageHasEscapedTitleAndPreviewMeta(t *testing.T) {
	h := shareSite(seeded(t, episodeShare()))
	rec := page(h, "/epiabc234", "")
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "text/html; charset=utf-8" {
		t.Fatalf("%d %q", rec.Code, rec.Header().Get("Content-Type"))
	}
	body := rec.Body.String()
	for _, want := range []string{
		`<html lang="en">`,
		`<meta property="og:title" content="` + escaped(evilTitle) + `">`,
		`<meta property="og:image" content="https://share.example.test/epiabc234/cover">`,
		`<meta property="og:url" content="https://share.example.test/epiabc234">`,
		`<meta property="og:site_name" content="BlackholeCast">`,
		`<meta name="twitter:card" content="summary_large_image">`,
		`<meta name="twitter:image" content="https://share.example.test/epiabc234/cover">`,
		`<meta name="twitter:title" content="` + escaped(evilTitle) + `">`,
		`<meta property="og:description" content="Plain text with &lt;tags&gt; &amp; ampersands.">`,
		`<h1>` + escaped(evilTitle) + `</h1>`,
		`Space &lt;b&gt;Talk&lt;/b&gt;`,
		`Open in BlackholeCast`, `Get the app`, `href="https://blackholecast.com/"`,
		`href="blackholecast://share/epiabc234"`, // same-site https never reaches the app: the button uses the scheme
	} {
		if !strings.Contains(body, want) {
			t.Errorf("page lacks %q", want)
		}
	}
	for _, bad := range []string{`<script`, `alert("x")`, `<b>Talk`, `javascript:`, `feeds.example.com`, `RSS`} {
		if strings.Contains(body, bad) {
			t.Errorf("page holds the unescaped %q", bad)
		}
	}
	if strings.Count(body, "<title>") != 1 || !strings.Contains(body, "<title>"+escaped(evilTitle)+" · BlackholeCast</title>") {
		t.Errorf("title element: %s", between(body, "<title>", "</title>"))
	}
}

func escaped(s string) string {
	return strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;", `"`, "&#34;", "'", "&#39;").Replace(s)
}

func between(s, a, b string) string {
	i := strings.Index(s, a)
	j := strings.Index(s, b)
	if i < 0 || j < i {
		return ""
	}
	return s[i : j+len(b)]
}

func TestSharePageIsLocalizedByAcceptLanguage(t *testing.T) {
	h := shareSite(seeded(t, episodeShare(), podcastShare(), radioShare()))
	for _, tc := range []struct {
		accept, lang string
		wants        []string
	}{
		{"", "en", []string{"Open in BlackholeCast", "Get the app", "https://blackholecast.com/"}},
		{"fr-FR,fr;q=0.9", "en", []string{"Open in BlackholeCast"}},
		{"*", "en", []string{"Open in BlackholeCast"}},
		{"es-ES,es;q=0.9,en;q=0.8", "es", []string{"Abrir en BlackholeCast", "Descargar la app", "https://blackholecast.com/es/"}},
		{"ca", "ca", []string{"Obre a BlackholeCast", "Descarrega l&#39;app", "https://blackholecast.com/ca/"}},
		{"en;q=0.5, ca;q=0.9", "ca", []string{"Obre a BlackholeCast"}},
		{"es;q=0, ca;q=0.1, en;q=0.05", "ca", []string{"Obre a BlackholeCast"}},
		{"CA-ES", "ca", []string{"Obre a BlackholeCast"}},
		{"es;q=0", "en", []string{"Open in BlackholeCast"}},
		{"de, es;q=0.4", "es", []string{"Abrir en BlackholeCast"}},
		{"\x00\xff;;,,q=", "en", []string{"Open in BlackholeCast"}},
		{strings.Repeat("x,", 5000) + "es", "en", []string{"Open in BlackholeCast"}},
	} {
		rec := page(h, "/epiabc234", tc.accept)
		body := rec.Body.String()
		if rec.Code != 200 || !strings.Contains(body, `<html lang="`+tc.lang+`">`) {
			t.Errorf("Accept-Language %q: %d, lang attribute: %s", tc.accept, rec.Code, between(body, "<html", ">"))
		}
		for _, w := range tc.wants {
			if !strings.Contains(body, w) {
				t.Errorf("Accept-Language %q: page lacks %q", tc.accept, w)
			}
		}
		if rec.Header().Get("Vary") != "Accept-Language" {
			t.Errorf("Vary = %q", rec.Header().Get("Vary"))
		}
	}
	// Kind labels and description fallbacks in every language.
	for _, tc := range []struct{ target, lang, want string }{
		{"/podabc234", "es", "Un podcast compartido con BlackholeCast"},
		{"/podabc234", "ca", "Un podcast compartit amb BlackholeCast"},
		{"/podabc234", "en", "A podcast shared with BlackholeCast"},
		{"/radabc234", "es", "Una emisora de radio compartida con BlackholeCast"},
		{"/radabc234", "ca", "Una emissora de ràdio compartida amb BlackholeCast"},
		{"/radabc234", "en", "A radio station shared with BlackholeCast"},
	} {
		body := page(h, tc.target, tc.lang).Body.String()
		if !strings.Contains(body, `<meta property="og:description" content="`+tc.want+`">`) {
			t.Errorf("%s %s: og:description is not %q", tc.target, tc.lang, tc.want)
		}
	}
}

func TestSharePageByKind(t *testing.T) {
	h := shareSite(seeded(t, podcastShare(), radioShare(), store.Share{Code: "noimg2345", Kind: "podcast", FeedURL: "https://f.example.com/a.xml", Title: "No cover"}))
	pod := page(h, "/podabc234", "").Body.String()
	// The page never publishes the feed URL (S8): a feed shared before the
	// private-feed rule may still carry a token.
	if strings.Contains(pod, "feeds.example.com") || strings.Contains(pod, "RSS") {
		t.Error("podcast page shows the feed URL")
	}
	radio := page(h, "/radabc234", "").Body.String()
	if strings.Contains(radio, "RSS") || !strings.Contains(radio, `src="/radabc234/cover"`) || !strings.Contains(radio, `og:image" content="https://share.example.test/radabc234/cover"`) || !strings.Contains(radio, `content="summary_large_image"`) {
		t.Errorf("radio page: %s", radio)
	}
	noimg := page(h, "/noimg2345", "").Body.String()
	// A record without a cover shows the BlackholeCast default through the same route.
	if !strings.Contains(noimg, `og:image" content="https://share.example.test/noimg2345/cover"`) || !strings.Contains(noimg, `twitter:image" content="https://share.example.test/noimg2345/cover"`) || !strings.Contains(noimg, `src="/noimg2345/cover"`) {
		t.Errorf("a record without a cover must advertise the default: %s", noimg)
	}
	if !strings.Contains(pod, `<img`) || !strings.Contains(pod, `src="/podabc234/cover"`) {
		t.Errorf("the cover is shown through the share host: %s", between(pod, "<img", ">"))
	}
}

func TestSharePageKeepsAValidMinuteInTheLinks(t *testing.T) {
	h := shareSite(seeded(t, episodeShare()))
	body := page(h, "/epiabc234?t=750", "").Body.String()
	for _, want := range []string{`href="blackholecast://share/epiabc234?t=750"`, `<meta property="og:url" content="https://share.example.test/epiabc234?t=750">`} {
		if !strings.Contains(body, want) {
			t.Errorf("page lacks %q", want)
		}
	}
	for _, bad := range []string{"t=abc", "t=-1", "t=1.5", "t=99999999999", "t=1&t=2", "t=%3Cscript%3E", "t="} {
		b := page(h, "/epiabc234?"+bad, "").Body.String()
		if strings.Contains(b, "?t=") || strings.Contains(b, "script") && strings.Contains(b, "%3C") {
			t.Errorf("%s reached the page", bad)
		}
	}
	// Other query parameters never reach the page.
	if b := page(h, "/epiabc234?utm=<x>", "").Body.String(); strings.Contains(b, "utm") {
		t.Error("an unknown query parameter reached the page")
	}
}

func TestSharePageIsPrivateAndSelfContained(t *testing.T) {
	h := shareSite(seeded(t, episodeShare()))
	rec := page(h, "/epiabc234", "")
	body := rec.Body.String()
	if len(rec.Result().Cookies()) != 0 || rec.Header().Get("Set-Cookie") != "" {
		t.Error("the page sets a cookie")
	}
	csp := rec.Header().Get("Content-Security-Policy")
	for _, want := range []string{"default-src 'none'", "img-src 'self'", "style-src 'self'", "frame-ancestors 'none'", "base-uri 'none'", "form-action 'none'"} {
		if !strings.Contains(csp, want) {
			t.Errorf("CSP %q lacks %q", csp, want)
		}
	}
	if rec.Header().Get("Referrer-Policy") != "no-referrer" || rec.Header().Get("X-Content-Type-Options") != "nosniff" {
		t.Errorf("headers: %v", rec.Header())
	}
	if strings.Contains(body, "<script") || strings.Contains(body, " style=") || strings.Contains(body, "<style") || strings.Contains(body, "@import") {
		t.Error("the page has script or inline style")
	}
	// Every resource the browser loads comes from the share host.
	for _, m := range regexp.MustCompile(`<(?:img|link|script|iframe|source)[^>]*\b(?:src|href)="([^"]*)"`).FindAllStringSubmatch(body, -1) {
		if u := m[1]; strings.Contains(u, "//") && !strings.HasPrefix(u, "https://"+shareHost+"/") {
			t.Errorf("third-party resource %q", u)
		}
	}
	css := page(h, "/static/share.css", "")
	if css.Code != 200 || !strings.HasPrefix(css.Header().Get("Content-Type"), "text/css") || strings.Contains(css.Body.String(), "url(http") || strings.Contains(css.Body.String(), "@import") {
		t.Errorf("css: %d %q", css.Code, css.Header().Get("Content-Type"))
	}
}

// The stylesheet is cached for a day by browsers and the CDN, so its URL
// carries a digest of its content: a deploy that changes the styles
// changes the URL the page asks for.
func TestSharePageStylesheetURLCarriesTheStylesVersion(t *testing.T) {
	h := shareSite(seeded(t))
	for _, target := range []string{"/epiabc234", "/nosuchcode"} {
		body := page(h, target, "es").Body.String()
		m := regexp.MustCompile(`<link rel="stylesheet" href="(/static/share\.css\?v=([0-9a-f]{12}))">`).FindStringSubmatch(body)
		if m == nil {
			t.Fatalf("%s: no versioned stylesheet link in %s", target, body)
		}
		sum := sha256.Sum256(page(h, "/static/share.css", "").Body.Bytes())
		if m[2] != hex.EncodeToString(sum[:6]) {
			t.Errorf("%s: version %s is not the digest of the served stylesheet", target, m[2])
		}
		if css := page(h, m[1], ""); css.Code != 200 || !strings.HasPrefix(css.Header().Get("Content-Type"), "text/css") {
			t.Errorf("%s: versioned stylesheet: %d %q", m[1], css.Code, css.Header().Get("Content-Type"))
		}
	}
}

func TestShareUnknownCodeIs404PageWithGetTheApp(t *testing.T) {
	h := shareSite(seeded(t))
	for _, target := range []string{"/nosuchcode", "/short", "/UPPERCASE9", "/a/b/c", "/.env", "/epiabc234/other", "/v1/shares/x", "/health", "/robots.txt"} {
		rec := page(h, target, "es")
		body := rec.Body.String()
		if rec.Code != 404 || rec.Header().Get("Content-Type") != "text/html; charset=utf-8" ||
			!strings.Contains(body, "Descargar la app") || !strings.Contains(body, `<meta name="robots" content="noindex">`) || strings.Contains(body, "og:image") {
			t.Errorf("%s: %d %q", target, rec.Code, rec.Header().Get("Content-Type"))
		}
	}
	rec := page(h, "/nosuchcode", "ca")
	if !strings.Contains(rec.Body.String(), "Descarrega") || rec.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("404 in Catalan: %s", rec.Header().Get("Cache-Control"))
	}
}

func TestShareRootSendsToTheLocalizedLanding(t *testing.T) {
	h := shareSite(seeded(t))
	for accept, want := range map[string]string{"": "https://blackholecast.com/", "es": "https://blackholecast.com/es/", "ca": "https://blackholecast.com/ca/"} {
		rec := page(h, "/", accept)
		if rec.Code != http.StatusFound || rec.Header().Get("Location") != want {
			t.Errorf("%q: %d %q", accept, rec.Code, rec.Header().Get("Location"))
		}
	}
}

func TestSharePageStoreFailureIsAFixed503(t *testing.T) {
	f := seeded(t, episodeShare())
	var logs bytes.Buffer
	h := shareSite(f, httpapi.WithLogger(slog.New(slog.NewJSONHandler(&logs, nil))))
	f.FailNext(context.DeadlineExceeded)
	rec := page(h, "/epiabc234", "")
	if rec.Code != 503 || strings.Contains(rec.Body.String(), "deadline") || !strings.Contains(rec.Body.String(), "Get the app") {
		t.Errorf("%d %s", rec.Code, rec.Body)
	}
	if strings.Contains(logs.String(), "epiabc234") {
		t.Errorf("log holds the code: %s", logs.String())
	}
}

func TestSharePageLogsNothingPerVisit(t *testing.T) {
	var logs bytes.Buffer
	h := shareSite(seeded(t, episodeShare()), httpapi.WithLogger(slog.New(slog.NewJSONHandler(&logs, nil))))
	for _, target := range []string{"/epiabc234", "/epiabc234?t=5", "/nosuchcode", "/epiabc234/cover", "/static/share.css", "/.well-known/apple-app-site-association"} {
		req := httptest.NewRequest(http.MethodGet, target, nil)
		req.Host, req.RemoteAddr = shareHost, "198.51.100.9:5555"
		req.Header.Set("User-Agent", "WhatsApp/2.23 secret-agent")
		h.ServeHTTP(httptest.NewRecorder(), req)
	}
	if logs.Len() != 0 {
		t.Errorf("log lines for visits: %s", logs.String())
	}
}

func TestSharePageRateLimitPerIP(t *testing.T) {
	h := shareSite(seeded(t, episodeShare()), httpapi.WithShareLimits(httpapi.ShareLimits{Create: 10, CreateWindow: time.Hour, View: 2, ViewWindow: time.Minute}))
	get := func(ip string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, "/epiabc234", nil)
		req.Host, req.RemoteAddr = shareHost, ip
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		return rec
	}
	get("192.0.2.1:1")
	get("192.0.2.1:2")
	rec := get("192.0.2.1:3")
	if rec.Code != http.StatusTooManyRequests || rec.Header().Get("Retry-After") == "" || !strings.Contains(rec.Body.String(), "Get the app") {
		t.Errorf("%d %q", rec.Code, rec.Header().Get("Retry-After"))
	}
	if get("192.0.2.2:1").Code != 200 {
		t.Error("another IP is limited too")
	}
}

func TestShareWellKnownFilesFromConfig(t *testing.T) {
	appleOpt, err := httpapi.WithAppleApp("ABCDE12345", "com.blackholecast.app")
	if err != nil {
		t.Fatal(err)
	}
	sha1, sha2 := strings.Repeat("AB:", 31)+"AB", strings.Repeat("0F:", 31)+"0F"
	androidOpt, err := httpapi.WithAndroidApp("com.blackholecast.app", []string{sha1, strings.ToLower(sha2)})
	if err != nil {
		t.Fatal(err)
	}
	h := shareSite(seeded(t), appleOpt, androidOpt)

	rec := page(h, "/.well-known/apple-app-site-association", "")
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "application/json" || rec.Header().Get("Set-Cookie") != "" {
		t.Fatalf("aasa: %d %q", rec.Code, rec.Header().Get("Content-Type"))
	}
	var aasa struct {
		Applinks struct {
			Details []struct {
				AppIDs     []string `json:"appIDs"`
				Components []struct {
					Path    string `json:"/"`
					Exclude bool   `json:"exclude"`
				} `json:"components"`
			} `json:"details"`
		} `json:"applinks"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &aasa); err != nil {
		t.Fatal(err)
	}
	d := aasa.Applinks.Details
	if len(d) != 1 || len(d[0].AppIDs) != 1 || d[0].AppIDs[0] != "ABCDE12345.com.blackholecast.app" || len(d[0].Components) < 2 {
		t.Fatalf("aasa = %s", rec.Body)
	}
	// The covers and the stylesheet are not app links; every other path is.
	excluded := map[string]bool{}
	for _, c := range d[0].Components[:len(d[0].Components)-1] {
		excluded[c.Path] = c.Exclude
	}
	if last := d[0].Components[len(d[0].Components)-1]; last.Path != "/*" || last.Exclude || !excluded["/*/cover"] || !excluded["/static/*"] || !excluded["/.well-known/*"] {
		t.Errorf("components = %s", rec.Body)
	}

	rec = page(h, "/.well-known/assetlinks.json", "")
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "application/json" {
		t.Fatalf("assetlinks: %d %q", rec.Code, rec.Header().Get("Content-Type"))
	}
	var links []struct {
		Relation []string `json:"relation"`
		Target   struct {
			Namespace string   `json:"namespace"`
			Package   string   `json:"package_name"`
			Prints    []string `json:"sha256_cert_fingerprints"`
		} `json:"target"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &links); err != nil {
		t.Fatal(err)
	}
	if len(links) != 1 || links[0].Relation[0] != "delegate_permission/common.handle_all_urls" || links[0].Target.Namespace != "android_app" ||
		links[0].Target.Package != "com.blackholecast.app" || len(links[0].Target.Prints) != 2 ||
		links[0].Target.Prints[0] != sha1 || links[0].Target.Prints[1] != sha2 {
		t.Errorf("assetlinks = %s", rec.Body)
	}
}

func TestShareWellKnownFilesAreAbsentWithoutConfig(t *testing.T) {
	h := shareSite(seeded(t))
	for _, p := range []string{"/.well-known/apple-app-site-association", "/.well-known/assetlinks.json"} {
		rec := page(h, p, "")
		if rec.Code != 404 {
			t.Errorf("%s: %d, want 404", p, rec.Code)
		}
		if strings.Contains(rec.Body.String(), "applinks") || strings.Contains(rec.Body.String(), "android_app") {
			t.Errorf("%s: %s", p, rec.Body)
		}
	}
	// Each half is independent.
	apple, _ := httpapi.WithAppleApp("ABCDE12345", "com.blackholecast.app")
	h = shareSite(seeded(t), apple)
	if page(h, "/.well-known/apple-app-site-association", "").Code != 200 || page(h, "/.well-known/assetlinks.json", "").Code != 404 {
		t.Error("the Apple file needs only the Apple settings")
	}
}

func TestShareAppLinkSettingsAreValidated(t *testing.T) {
	good := strings.Repeat("AB:", 31) + "AB"
	for _, team := range []string{"", "abcde12345", "ABCDE1234", "ABCDE123456", "ABCDE1234!", "ABCDE 2345"} {
		if _, err := httpapi.WithAppleApp(team, "com.blackholecast.app"); err == nil {
			t.Errorf("team id %q accepted", team)
		}
	}
	if _, err := httpapi.WithAppleApp("ABCDE12345", ""); err == nil {
		t.Error("empty bundle id accepted")
	}
	for _, pkg := range []string{"", "com", "Com.Foo", "com..foo", "com.foo bar", "com.foo\"x"} {
		if _, err := httpapi.WithAndroidApp(pkg, []string{good}); err == nil {
			t.Errorf("package %q accepted", pkg)
		}
	}
	for _, sum := range []string{"", "AB:CD", strings.Repeat("AB", 32), strings.Repeat("ZZ:", 31) + "ZZ", good + ":AB"} {
		if _, err := httpapi.WithAndroidApp("com.blackholecast.app", []string{good, sum}); err == nil {
			t.Errorf("fingerprint %q accepted", sum)
		}
	}
	if _, err := httpapi.WithAndroidApp("com.blackholecast.app", nil); err == nil {
		t.Error("no fingerprint accepted")
	}
}

func TestShareHostOnlyServesShareRoutes(t *testing.T) {
	f := seeded(t, episodeShare())
	h := shareSite(f)
	for _, target := range []string{"/v1/shares/epiabc234", "/health", "/v1/discover/trending"} {
		if rec := page(h, target, ""); rec.Code != 404 || strings.Contains(rec.Header().Get("Content-Type"), "json") {
			t.Errorf("%s on the share host: %d %q", target, rec.Code, rec.Header().Get("Content-Type"))
		}
	}
	req := httptest.NewRequest(http.MethodPost, "/epiabc234", nil)
	req.Host = shareHost
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusMethodNotAllowed && rec.Code != http.StatusNotFound {
		t.Errorf("POST on the share host: %d", rec.Code)
	}
}

// ---- cover proxy ----

type upstream struct {
	srv  *httptest.Server
	hits atomic.Int32
}

func newUpstream(t *testing.T, handler http.HandlerFunc) *upstream {
	t.Helper()
	u := &upstream{}
	u.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		u.hits.Add(1)
		handler(w, r)
	}))
	t.Cleanup(u.srv.Close)
	return u
}

func jpegBytes(t *testing.T, w, h int) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			img.Set(x, y, color.RGBA{uint8(x * 7), uint8(y * 3), uint8(x ^ y), 255})
		}
	}
	var b bytes.Buffer
	if err := jpeg.Encode(&b, img, &jpeg.Options{Quality: 95}); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

func pngBytes(t *testing.T, w, h int, alpha uint8) []byte {
	t.Helper()
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			img.Set(x, y, color.NRGBA{200, 30, 30, alpha})
		}
	}
	var b bytes.Buffer
	if err := png.Encode(&b, img); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

// coverSite serves one record whose cover is at url, fetching through the
// plain test client (the default client refuses loopback addresses).
func coverSite(t *testing.T, imageURL string, opts ...httpapi.Option) http.Handler {
	t.Helper()
	s := podcastShare()
	s.ImageURL = imageURL
	all := append([]httpapi.Option{httpapi.WithShareImageClient(&http.Client{Timeout: 2 * time.Second})}, opts...)
	return shareSite(seeded(t, s), all...)
}

// pngHeader is the start of a PNG that declares w by h pixels: enough for the
// size check, far too little to decode.
func pngHeader(w, h uint32) []byte {
	ihdr := make([]byte, 13)
	binary.BigEndian.PutUint32(ihdr[0:], w)
	binary.BigEndian.PutUint32(ihdr[4:], h)
	ihdr[8], ihdr[9] = 8, 6 // 8 bits, RGBA
	chunk := func(kind string, data []byte) []byte {
		out := binary.BigEndian.AppendUint32(nil, uint32(len(data)))
		out = append(out, kind...)
		out = append(out, data...)
		return binary.BigEndian.AppendUint32(out, crc32.ChecksumIEEE(append([]byte(kind), data...)))
	}
	return append(append([]byte("\x89PNG\r\n\x1a\n"), chunk("IHDR", ihdr)...), chunk("IEND", nil)...)
}

func TestShareCoverIsFetchedOnceResizedAndCached(t *testing.T) {
	big := jpegBytes(t, 1600, 1200)
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/jpeg")
		w.Write(big)
	})
	h := coverSite(t, up.srv.URL+"/cover.jpg")
	rec := page(h, "/podabc234/cover", "")
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "image/jpeg" ||
		rec.Header().Get("Cache-Control") != "public, max-age=86400" || rec.Header().Get("X-Content-Type-Options") != "nosniff" {
		t.Fatalf("%d %v", rec.Code, rec.Header())
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(rec.Body.Bytes()))
	if err != nil || cfg.Width != 600 || cfg.Height != 450 {
		t.Errorf("served image %dx%d err %v, want 600x450", cfg.Width, cfg.Height, err)
	}
	if rec.Body.Len() > 300<<10 || rec.Body.Len() >= len(big) {
		t.Errorf("served %d bytes from %d", rec.Body.Len(), len(big))
	}
	page(h, "/podabc234/cover", "")
	if up.hits.Load() != 1 {
		t.Errorf("upstream hit %d times, want 1 (cached)", up.hits.Load())
	}
}

func TestShareCoverSmallImageIsServedAsIs(t *testing.T) {
	small := jpegBytes(t, 300, 300)
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/octet-stream") // the header is not trusted
		w.Write(small)
	})
	rec := page(coverSite(t, up.srv.URL+"/c"), "/podabc234/cover", "")
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "image/jpeg" || !bytes.Equal(rec.Body.Bytes(), small) {
		t.Errorf("%d %q", rec.Code, rec.Header().Get("Content-Type"))
	}
}

func TestShareCoverTransparentPNGBecomesJPEGOnWhite(t *testing.T) {
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(pngBytes(t, 1000, 1000, 0)) })
	rec := page(coverSite(t, up.srv.URL+"/c.png"), "/podabc234/cover", "")
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "image/jpeg" {
		t.Fatalf("%d %q", rec.Code, rec.Header().Get("Content-Type"))
	}
	img, err := jpeg.Decode(bytes.NewReader(rec.Body.Bytes()))
	if err != nil {
		t.Fatal(err)
	}
	if r, g, b, _ := img.At(10, 10).RGBA(); r>>8 < 240 || g>>8 < 240 || b>>8 < 240 {
		t.Errorf("transparent area = %d %d %d, want white", r>>8, g>>8, b>>8)
	}
}

func TestShareCoverRefusesWhatIsNotASmallImage(t *testing.T) {
	huge := jpegBytes(t, 700, 700)
	for name, handler := range map[string]http.HandlerFunc{
		"html": func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "image/jpeg")
			w.Write([]byte("<html>not an image</html>"))
		},
		"svg": func(w http.ResponseWriter, r *http.Request) {
			w.Write([]byte(`<svg xmlns="http://www.w3.org/2000/svg"><script>1</script></svg>`))
		},
		"404": func(w http.ResponseWriter, r *http.Request) { http.NotFound(w, r) },
		"500": func(w http.ResponseWriter, r *http.Request) { http.Error(w, "x", 500) },
		"over 5 MiB": func(w http.ResponseWriter, r *http.Request) {
			w.Write(append(huge[:len(huge):len(huge)], make([]byte, 5<<20)...))
		},
		"truncated":   func(w http.ResponseWriter, r *http.Request) { w.Write(huge[:len(huge)/2]) },
		"pixel bomb":  func(w http.ResponseWriter, r *http.Request) { w.Write(pngHeader(20000, 20000)) },
		"slow":        func(w http.ResponseWriter, r *http.Request) { time.Sleep(600 * time.Millisecond); w.Write(huge) },
		"empty":       func(w http.ResponseWriter, r *http.Request) {},
		"redirect x4": func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, r.URL.Path+"x", http.StatusFound) },
	} {
		t.Run(name, func(t *testing.T) {
			up := newUpstream(t, handler)
			h := coverSite(t, up.srv.URL+"/c", httpapi.WithShareImageClient(&http.Client{Timeout: 300 * time.Millisecond}))
			start := time.Now()
			rec := page(h, "/podabc234/cover", "")
			assertDefaultCover(t, rec)
			if d := time.Since(start); d > 3*time.Second {
				t.Errorf("took %v", d)
			}
			// The failure is remembered for a while: no new upstream request.
			before := up.hits.Load()
			page(h, "/podabc234/cover", "")
			if up.hits.Load() != before {
				t.Error("a failed cover is fetched again at once")
			}
		})
	}
}

func TestShareCoverNonImageSmallFormatsAreLimited(t *testing.T) {
	gifSmall := []byte("GIF89a\x40\x00\x40\x00\x80\x00\x00\x00\x00\x00\xff\xff\xff!\xf9\x04\x01\x00\x00\x00\x00,\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02D\x01\x00;")
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(gifSmall) })
	rec := page(coverSite(t, up.srv.URL+"/c.gif"), "/podabc234/cover", "")
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "image/gif" {
		t.Errorf("small gif: %d %q", rec.Code, rec.Header().Get("Content-Type"))
	}
	bigGIF := append(append([]byte{}, gifSmall[:len(gifSmall)-1]...), append(make([]byte, 400<<10), ';')...)
	up2 := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(bigGIF) })
	if rec := page(coverSite(t, up2.srv.URL+"/c.gif"), "/podabc234/cover", ""); !isDefaultCover(rec) {
		t.Errorf("big gif: %d, want the default (it cannot be resized)", rec.Code)
	}
}

func TestShareCoverFollowsAFewRedirects(t *testing.T) {
	img := jpegBytes(t, 200, 200)
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/a":
			http.Redirect(w, r, "/b", http.StatusFound)
		case "/b":
			http.Redirect(w, r, "/final.jpg", http.StatusMovedPermanently)
		default:
			w.Write(img)
		}
	})
	if rec := page(coverSite(t, up.srv.URL+"/a"), "/podabc234/cover", ""); rec.Code != 200 {
		t.Errorf("two redirects: %d", rec.Code)
	}
}

func TestShareCoverNeverFetchesPrivateAddresses(t *testing.T) {
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(jpegBytes(t, 100, 100)) })
	// No injected client: the default one must refuse the loopback listener.
	s := podcastShare()
	s.ImageURL = up.srv.URL + "/c.jpg"
	h := httpapi.NewShareHandler(httpapi.WithShares(seeded(t, s)), httpapi.WithShareHost(shareHost))
	rec := page(h, "/podabc234/cover", "")
	assertDefaultCover(t, rec)
	if up.hits.Load() != 0 {
		t.Errorf("the server connected to a loopback address (%d requests)", up.hits.Load())
	}
}

func TestShareCoverCacheIsBounded(t *testing.T) {
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(jpegBytes(t, 50, 50)) })
	var all []store.Share
	for i, c := range []string{"covaaaaaa", "covbbbbbb", "covcccccc"} {
		all = append(all, store.Share{Code: c, Kind: "podcast", FeedURL: "https://f.example.com/" + c, Title: c, ImageURL: up.srv.URL + "/" + string(rune('a'+i))})
	}
	h := shareSite(seeded(t, all...), httpapi.WithShareImageClient(&http.Client{Timeout: time.Second}), httpapi.WithCacheSize(2))
	for _, c := range []string{"covaaaaaa", "covbbbbbb", "covcccccc"} {
		if rec := page(h, "/"+c+"/cover", ""); rec.Code != 200 {
			t.Fatalf("%s: %d", c, rec.Code)
		}
	}
	if up.hits.Load() != 3 {
		t.Fatalf("hits = %d", up.hits.Load())
	}
	page(h, "/covcccccc/cover", "") // newest: still cached
	page(h, "/covbbbbbb/cover", "")
	if up.hits.Load() != 3 {
		t.Errorf("recent entries were not kept: %d", up.hits.Load())
	}
	page(h, "/covaaaaaa/cover", "") // the oldest was evicted
	if up.hits.Load() != 4 {
		t.Errorf("the cache grew past its bound: %d hits", up.hits.Load())
	}
}

func TestShareCoverUnknownCodeIs404(t *testing.T) {
	h := coverSite(t, "")
	for _, target := range []string{"/nosuchcode/cover", "/BAD/cover"} {
		if rec := page(h, target, ""); rec.Code != 404 {
			t.Errorf("%s: %d", target, rec.Code)
		}
	}
}

// defaultCoverBytes is what a record without a cover is served.
func defaultCoverBytes(t *testing.T) []byte {
	t.Helper()
	rec := page(coverSite(t, ""), "/podabc234/cover", "")
	if rec.Code != 200 {
		t.Fatalf("default cover: %d", rec.Code)
	}
	return rec.Body.Bytes()
}

func isDefaultCover(rec *httptest.ResponseRecorder) bool {
	return rec.Code == 200 && strings.HasPrefix(rec.Header().Get("Content-Type"), "image/") && rec.Header().Get("Cache-Control") == "public, max-age=300"
}

func assertDefaultCover(t *testing.T, rec *httptest.ResponseRecorder) {
	t.Helper()
	if !isDefaultCover(rec) {
		t.Fatalf("want the default cover, got %d %q cache %q (%d bytes)", rec.Code, rec.Header().Get("Content-Type"), rec.Header().Get("Cache-Control"), rec.Body.Len())
	}
	cfg, _, err := image.DecodeConfig(bytes.NewReader(rec.Body.Bytes()))
	if err != nil || cfg.Width != 600 || cfg.Height != 600 || rec.Body.Len() > 100<<10 {
		t.Errorf("default cover: %v %dx%d %d bytes", err, cfg.Width, cfg.Height, rec.Body.Len())
	}
	if rec.Header().Get("Content-Length") != fmt.Sprint(rec.Body.Len()) || rec.Header().Get("X-Content-Type-Options") != "nosniff" {
		t.Errorf("headers: %v", rec.Header())
	}
}

func TestShareCoverNoImageIsTheDefault(t *testing.T) {
	assertDefaultCover(t, page(coverSite(t, ""), "/podabc234/cover", ""))
}

func TestShareCoverUnusableImagesAreTheDefault(t *testing.T) {
	want := defaultCoverBytes(t)
	ico := append([]byte{0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0}, make([]byte, 200)...)
	for name, body := range map[string][]byte{
		"ico":          ico,
		"tiny png":     pngBytes(t, 16, 16, 255),
		"thin jpeg":    jpegBytes(t, 600, 63),
		"tiny gif":     gifHeader(32, 32),
		"tiny webp":    webpHeader(16, 16),
		"not an image": []byte("<html></html>"),
	} {
		t.Run(name, func(t *testing.T) {
			up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(body) })
			rec := page(coverSite(t, up.srv.URL+"/c"), "/podabc234/cover", "")
			assertDefaultCover(t, rec)
			if !bytes.Equal(rec.Body.Bytes(), want) {
				t.Error("not the default image")
			}
		})
	}
}

func TestShareCoverFetchErrorIsTheDefault(t *testing.T) {
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) {})
	url := up.srv.URL + "/c"
	up.srv.Close() // connection refused
	assertDefaultCover(t, page(coverSite(t, url), "/podabc234/cover", ""))
}

func TestShareCoverSmallestAllowedImageIsServed(t *testing.T) {
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(jpegBytes(t, 64, 64)) })
	rec := page(coverSite(t, up.srv.URL+"/c"), "/podabc234/cover", "")
	if rec.Code != 200 || rec.Header().Get("Cache-Control") != "public, max-age=86400" {
		t.Errorf("%d %q", rec.Code, rec.Header().Get("Cache-Control"))
	}
}

// webpHeader is a RIFF/WEBP VP8X header that declares w by h pixels.
func webpHeader(w, h int) []byte {
	b := []byte("RIFF\x16\x00\x00\x00WEBPVP8X\x0a\x00\x00\x00\x00\x00\x00\x00")
	b = append(b, byte(w-1), byte((w-1)>>8), byte((w-1)>>16), byte(h-1), byte((h-1)>>8), byte((h-1)>>16))
	return b
}

func gifHeader(w, h uint16) []byte {
	b := []byte("GIF89a")
	b = binary.LittleEndian.AppendUint16(b, w)
	b = binary.LittleEndian.AppendUint16(b, h)
	return append(b, 0x00, 0x00, 0x00, ';')
}

func TestShareCoverGIFAndWebPKeepTheDimensionCap(t *testing.T) {
	for name, data := range map[string][]byte{
		"gif 20000x20000":  gifHeader(20000, 20000),
		"gif 4000x4000":    gifHeader(4000, 4000),
		"webp 20000x20000": webpHeader(20000, 20000),
		"webp 4000x4000":   webpHeader(4000, 4000),
		"webp truncated":   []byte("RIFF\x04\x00\x00\x00WEBPVP8X"),
	} {
		up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(data) })
		if rec := page(coverSite(t, up.srv.URL+"/c"), "/podabc234/cover", ""); !isDefaultCover(rec) {
			t.Errorf("%s: %d, want 404", name, rec.Code)
		}
	}
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(webpHeader(600, 600)) })
	if rec := page(coverSite(t, up.srv.URL+"/c"), "/podabc234/cover", ""); rec.Code != 200 || rec.Header().Get("Content-Type") != "image/webp" {
		t.Errorf("webp 600x600: %d %q", rec.Code, rec.Header().Get("Content-Type"))
	}
}

// The https link of the page is same-site, which no platform hands to the
// app: the primary button uses the custom scheme the app accepts (share-links
// S5, S8, T7).
func TestSharePageButtonOpensTheAppScheme(t *testing.T) {
	h := shareSite(seeded(t, episodeShare(), podcastShare(), radioShare()))
	for _, tc := range []struct{ target, lang, want string }{
		{"/epiabc234", "en", `<a class="btn primary" href="blackholecast://share/epiabc234">`},
		{"/epiabc234?t=750", "en", `<a class="btn primary" href="blackholecast://share/epiabc234?t=750">`},
		{"/epiabc234", "es", `href="blackholecast://share/epiabc234"><svg viewBox="0 0 16 16" aria-hidden="true" focusable="false"><path d="M4 2.5l9 5.5-9 5.5z"/></svg>Abrir en BlackholeCast</a>`},
		{"/epiabc234", "ca", `href="blackholecast://share/epiabc234"><svg viewBox="0 0 16 16" aria-hidden="true" focusable="false"><path d="M4 2.5l9 5.5-9 5.5z"/></svg>Obre a BlackholeCast</a>`},
		{"/podabc234", "en", `<a class="btn primary" href="blackholecast://share/podabc234">`},
		{"/radabc234", "en", `<a class="btn primary" href="blackholecast://share/radabc234">`},
	} {
		rec := page(h, tc.target, tc.lang)
		body := rec.Body.String()
		if !strings.Contains(body, tc.want) {
			t.Errorf("%s (%s) lacks %q", tc.target, tc.lang, tc.want)
		}
		// The redundant "Didn't open?" link is gone; "Get the app" stays.
		for _, gone := range []string{`class="fallback"`, "Didn&#39;t open", "No se abrió", "No s&#39;ha obert"} {
			if strings.Contains(body, gone) {
				t.Errorf("%s (%s) still has %q", tc.target, tc.lang, gone)
			}
		}
		if !strings.Contains(body, `class="btn" href="https://blackholecast.com/`) {
			t.Errorf("%s (%s) lost the Get the app button", tc.target, tc.lang)
		}
		csp := rec.Header().Get("Content-Security-Policy")
		if strings.Contains(csp, "navigate-to") || strings.Contains(body, "<script") {
			t.Errorf("CSP %q or script blocks the scheme link", csp)
		}
	}
	// A minute that is not digits, or on a podcast, never reaches the link.
	for _, target := range []string{"/epiabc234?t=abc", "/epiabc234?t=1&t=2", "/epiabc234?t=%3Cx%3E", "/podabc234?t=750"} {
		b := page(h, target, "").Body.String()
		if !strings.Contains(b, `class="btn primary" href="blackholecast://share/`) || strings.Contains(b, "blackholecast://share/epiabc234?") || strings.Contains(b, "blackholecast://share/podabc234?") {
			t.Errorf("%s: %s", target, between(b, `href="blackholecast:`, `"`))
		}
	}
	// Error pages have nothing to open.
	if b := page(h, "/nosuchcode", "").Body.String(); strings.Contains(b, "blackholecast://") {
		t.Error("the 404 page links to the app scheme")
	}
}

// ---- public JSON of a code (T7) ----

func TestShareHostServesTheRecordAsJSON(t *testing.T) {
	h := shareSite(seeded(t, episodeShare(), radioShare()))
	rec := page(h, "/epiabc234.json", "")
	want := `{"code":"epiabc234","url":"https://share.example.test/epiabc234","kind":"episode","feedUrl":"https://feeds.example.com/show.xml?a=1\u0026b=2","episodeGuid":"g1","podcastGuid":null,"stationId":null,"title":` + jsonString(t, evilTitle) + `,"podcastTitle":"Space \u003cb\u003eTalk\u003c/b\u003e","imageUrl":"https://cdn.example.com/cover.jpg","description":"Plain text with \u003ctags\u003e \u0026 ampersands.","durationSeconds":null}`
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "application/json" || strings.TrimSpace(rec.Body.String()) != want {
		t.Errorf("%d %q\n got %s\nwant %s", rec.Code, rec.Header().Get("Content-Type"), rec.Body, want)
	}
	if rec.Header().Get("Set-Cookie") != "" {
		t.Error("cookie on the JSON")
	}
	if r := page(h, "/radabc234.json", ""); r.Code != 200 || !strings.Contains(r.Body.String(), `"stationId":"curated:rne"`) {
		t.Errorf("radio: %d %s", r.Code, r.Body)
	}
}

func jsonString(t *testing.T, s string) string {
	t.Helper()
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	if err := enc.Encode(s); err != nil {
		t.Fatal(err)
	}
	return strings.TrimSpace(buf.String())
}

func TestShareJSONUnknownOrMalformedIs404(t *testing.T) {
	h := shareSite(seeded(t, episodeShare()))
	for _, target := range []string{"/nosuchcode.json", "/short.json", "/.json", "/UPPERCASE9.json", "/epiabc234.json.json", "/epiabc234.JSON", "/epiabc234.json/cover"} {
		rec := page(h, target, "")
		if rec.Code != 404 || strings.Contains(rec.Header().Get("Content-Type"), "application/json") {
			t.Errorf("%s: %d %q", target, rec.Code, rec.Header().Get("Content-Type"))
		}
	}
}

func TestShareJSONStoreFailureIsAFixed503(t *testing.T) {
	f := seeded(t, episodeShare())
	h := shareSite(f)
	f.FailNext(context.DeadlineExceeded)
	rec := page(h, "/epiabc234.json", "")
	if rec.Code != 503 || strings.Contains(rec.Body.String(), "deadline") {
		t.Errorf("%d %s", rec.Code, rec.Body)
	}
}

func TestShareJSONLogsNothingAndSharesThePageLimit(t *testing.T) {
	var logs bytes.Buffer
	h := shareSite(seeded(t, episodeShare()), httpapi.WithLogger(slog.New(slog.NewJSONHandler(&logs, nil))),
		httpapi.WithShareLimits(httpapi.ShareLimits{Create: 10, CreateWindow: time.Hour, View: 2, ViewWindow: time.Minute}))
	get := func(target, ip string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, target, nil)
		req.Host, req.RemoteAddr = shareHost, ip
		req.Header.Set("User-Agent", "secret-agent")
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		return rec
	}
	get("/epiabc234.json", "192.0.2.1:1")
	get("/epiabc234", "192.0.2.1:2") // a page spends the same budget
	rec := get("/epiabc234.json", "192.0.2.1:3")
	if rec.Code != http.StatusTooManyRequests || rec.Header().Get("Retry-After") == "" {
		t.Errorf("%d %q", rec.Code, rec.Header().Get("Retry-After"))
	}
	if get("/epiabc234.json", "192.0.2.2:1").Code != 200 {
		t.Error("another IP is limited too")
	}
	if logs.Len() != 0 {
		t.Errorf("log lines for visits: %s", logs.String())
	}
}

// takenDown seeds a store with the three kinds and takes the episode down.
func takenDown(t *testing.T) *storetest.Fake {
	t.Helper()
	f := seeded(t, episodeShare(), podcastShare())
	if err := f.TakeDownShare(context.Background(), episodeShare().Code, t0); err != nil {
		t.Fatal(err)
	}
	return f
}

func TestShareTakenDownPageIs410PageWithGetTheApp(t *testing.T) {
	h := shareSite(takenDown(t))
	for lang, want := range map[string]string{"en": "Get the app", "es": "Descargar la app", "ca": "Descarrega l&#39;app"} {
		rec := page(h, "/epiabc234?t=90", lang)
		body := rec.Body.String()
		if rec.Code != http.StatusGone || rec.Header().Get("Content-Type") != "text/html; charset=utf-8" ||
			rec.Header().Get("Cache-Control") != "no-store" ||
			!strings.Contains(body, want) || !strings.Contains(body, `<meta name="robots" content="noindex">`) ||
			strings.Contains(body, "og:image") || strings.Contains(body, "epiabc234") || strings.Contains(body, "feeds.example.com") {
			t.Errorf("%s: %d %q cache %q\n%s", lang, rec.Code, rec.Header().Get("Content-Type"), rec.Header().Get("Cache-Control"), body)
		}
	}
	// Its own text, not the 404 one, in each language.
	for lang, notFound := range map[string]string{"en": "does not exist", "es": "no existe", "ca": "no existeix"} {
		if body := page(h, "/epiabc234", lang).Body.String(); strings.Contains(body, notFound) {
			t.Errorf("%s: the 410 page says the link does not exist", lang)
		}
	}
	for lang, want := range map[string]string{"en": "removed", "es": "retirado", "ca": "retirat"} {
		if body := page(h, "/epiabc234", lang).Body.String(); !strings.Contains(body, want) {
			t.Errorf("%s: the 410 page lacks %q", lang, want)
		}
	}
}

func TestShareTakenDownJSONAndCoverAre410(t *testing.T) {
	h := shareSite(takenDown(t))
	rec := page(h, "/epiabc234.json", "")
	if rec.Code != http.StatusGone || errorCode(t, rec) != "share_removed" || rec.Header().Get("Cache-Control") != "no-store" ||
		strings.Contains(rec.Body.String(), "feeds.example.com") {
		t.Errorf("json: %d %s", rec.Code, rec.Body)
	}
	rec = page(h, "/epiabc234/cover", "")
	if rec.Code != http.StatusGone || strings.HasPrefix(rec.Header().Get("Content-Type"), "image/") || rec.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("cover: %d %q %q", rec.Code, rec.Header().Get("Content-Type"), rec.Header().Get("Cache-Control"))
	}
	// The other record is untouched.
	for _, target := range []string{"/podabc234", "/podabc234.json", "/podabc234/cover"} {
		if rec := page(h, target, ""); rec.Code != http.StatusOK {
			t.Errorf("%s: %d", target, rec.Code)
		}
	}
}

// S8: the feed URL never reaches the HTML, not even through a description
// that quotes it (a record made before the private-feed rule may carry a
// token); the JSON keeps it for the app.
func TestShareHTMLDoesNotRepeatFeedURLFromDescription(t *testing.T) {
	for _, rec := range []store.Share{episodeShare(), podcastShare()} {
		rec.FeedURL = "https://feeds.example.org/launch.xml"
		rec.Description = "Subscribe to the RSS at " + rec.FeedURL + " today"
		h := shareSite(seeded(t, rec))
		r := page(h, "/"+rec.Code, "en")
		if r.Code != 200 || strings.Contains(r.Body.String(), rec.FeedURL) || !strings.Contains(r.Body.String(), "Subscribe to the RSS at") {
			t.Errorf("%s HTML: status=%d, contains feed=%t", rec.Kind, r.Code, strings.Contains(r.Body.String(), rec.FeedURL))
		}
		r = page(h, "/"+rec.Code+".json", "")
		if r.Code != 200 || decodeShare(t, r)["feedUrl"] != rec.FeedURL {
			t.Errorf("%s JSON: status=%d body=%s", rec.Kind, r.Code, r.Body)
		}
	}
}

// The page also never shows the feed URL when the title or the podcast title
// quotes it, in any place they appear; the JSON keeps them as stored.
func TestShareHTMLDoesNotRepeatFeedURLFromTitles(t *testing.T) {
	const feed = "https://feeds.example.org/launch.xml"
	for _, rec := range []store.Share{episodeShare(), podcastShare()} {
		rec.FeedURL = feed
		rec.Title = "Hear " + feed + " now"
		rec.PodcastTitle = "Show at " + feed
		if rec.Kind == "podcast" {
			rec.PodcastTitle = ""
		}
		h := shareSite(seeded(t, rec))
		r := page(h, "/"+rec.Code, "en")
		body := r.Body.String()
		if r.Code != 200 || strings.Contains(body, feed) {
			t.Errorf("%s HTML: status=%d, contains feed=%t\n%s", rec.Kind, r.Code, strings.Contains(body, feed), body)
		}
		for _, want := range []string{"<title>Hear  now · BlackholeCast</title>", `og:title" content="Hear  now"`, `twitter:title" content="Hear  now"`, "<h1>Hear  now</h1>"} {
			if !strings.Contains(body, want) {
				t.Errorf("%s HTML lacks %q", rec.Kind, want)
			}
		}
		if rec.Kind == "episode" && !strings.Contains(body, "<strong>Show at</strong>") {
			t.Errorf("episode HTML lacks the podcast line without the feed")
		}
		j := decodeShare(t, page(h, "/"+rec.Code+".json", ""))
		if j["title"] != rec.Title || j["feedUrl"] != feed {
			t.Errorf("%s JSON changed: %v", rec.Kind, j)
		}
	}
}

// A title that was only the feed URL leaves nothing to show: the page uses the
// kind label, and the podcast line is dropped.
func TestShareHTMLTitleThatWasOnlyTheFeedURLFallsBack(t *testing.T) {
	const feed = "https://feeds.example.org/launch.xml"
	rec := episodeShare()
	rec.FeedURL, rec.Title, rec.PodcastTitle = feed, feed, feed
	body := page(shareSite(seeded(t, rec)), "/"+rec.Code, "en").Body.String()
	if strings.Contains(body, feed) || strings.Contains(body, "<h1></h1>") || strings.Contains(body, "<title> ·") || strings.Contains(body, `class="from"`) {
		t.Errorf("empty titles shown:\n%s", body)
	}
	if !strings.Contains(body, "<h1>Episode</h1>") {
		t.Errorf("no fallback heading:\n%s", body)
	}
}
