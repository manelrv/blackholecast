package httpapi_test

import (
	"bytes"
	"context"
	"image"
	"image/color"
	"image/png"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
)

// The redesigned page (T10): orbit ring, vinyl radio, amber primary action,
// cover tint, self-hosted fonts.

func timedEpisode(duration int) store.Share {
	s := episodeShare()
	s.DurationSeconds = duration
	return s
}

// withTestImageClient lets the cover fetch reach the loopback test upstream
// (the default client refuses non-public addresses).
func withTestImageClient() httpapi.Option {
	return httpapi.WithShareImageClient(&http.Client{Timeout: 2 * time.Second})
}

func attr(t *testing.T, body, re string) string {
	t.Helper()
	m := regexp.MustCompile(re).FindStringSubmatch(body)
	if m == nil {
		t.Fatalf("page lacks %s:\n%s", re, body)
	}
	return m[1]
}

func TestSharePageEpisodeAtAMinuteDrawsTheArcOnTheRing(t *testing.T) {
	h := shareSite(seeded(t, timedEpisode(3504)))
	body := page(h, "/epiabc234?t=750", "").Body.String()
	for _, want := range []string{
		`<circle class="arc" cx="50" cy="50" r="46" pathLength="100" stroke-dasharray="21.40 100" transform="rotate(-90 50 50)"/>`,
		`<circle class="sat" cx="94.8" cy="39.7" r="3.8"/>`, // 750/3504 of the circle, clockwise from the top
		`<g class="tag" transform="translate(94.8 39.7)">`,
		`>12:30</text>`,
		`<b>From 12:30</b>`,
		`<progress value="750" max="3504" aria-label="From 12:30"></progress>`,
		`<b>12:30</b>`, `<span>58:24</span>`,
	} {
		if !strings.Contains(body, want) {
			t.Errorf("page lacks %q", want)
		}
	}
	if strings.Contains(body, `class="dash"`) || strings.Contains(body, `class="pulse"`) {
		t.Error("an episode ring is not the podcast or radio ring")
	}
}

func TestSharePageRingGeometry(t *testing.T) {
	for _, tc := range []struct {
		target   string
		duration int
		dash     string
		x, y     string
		tag      string
		rectX    string
	}{
		{"/epiabc234?t=900", 3600, "25.00 100", "96.0", "50.0", "15:00", "6"},   // a quarter: three o'clock
		{"/epiabc234?t=1800", 3600, "50.00 100", "50.0", "96.0", "30:00", "6"},  // half: six o'clock, tag on the right
		{"/epiabc234?t=2700", 3600, "75.00 100", "4.0", "50.0", "45:00", "-28"}, // three quarters: nine o'clock, tag on the left
		{"/epiabc234?t=3661", 7200, "50.85 100", "", "", "1:01:01", "-36"},      // an hour or more reads h:mm:ss; just past six o'clock, so the tag is on the left and wider
		{"/epiabc234?t=9999", 3600, "100.00 100", "50.0", "4.0", "2:46:39", ""}, // past the end counts as the end
	} {
		body := page(shareSite(seeded(t, timedEpisode(tc.duration))), tc.target, "").Body.String()
		if got := attr(t, body, `class="arc"[^>]*stroke-dasharray="([^"]*)"`); got != tc.dash {
			t.Errorf("%s: dasharray %q, want %q", tc.target, got, tc.dash)
		}
		if tc.x != "" && !strings.Contains(body, `<circle class="sat" cx="`+tc.x+`" cy="`+tc.y+`" r="3.8"/>`) {
			t.Errorf("%s: satellite is not at %s,%s: %s", tc.target, tc.x, tc.y, between(body, `class="sat"`, `/>`))
		}
		if !strings.Contains(body, `>`+tc.tag+`</text>`) {
			t.Errorf("%s: no tag %q", tc.target, tc.tag)
		}
		if tc.rectX != "" && !strings.Contains(body, `<rect x="`+tc.rectX+`" y="-13"`) {
			t.Errorf("%s: tag rect not at x=%s: %s", tc.target, tc.rectX, between(body, `<rect`, `/>`))
		}
	}
	// An hour-long label gets a wider tag.
	body := page(shareSite(seeded(t, timedEpisode(7200))), "/epiabc234?t=3661", "").Body.String()
	if !strings.Contains(body, `width="30" height="10"`) {
		t.Errorf("wide tag: %s", between(body, `<rect`, `/>`))
	}
}

func TestSharePageEpisodeWithoutAMinuteHasANeutralRing(t *testing.T) {
	h := shareSite(seeded(t, timedEpisode(3504)))
	body := page(h, "/epiabc234", "").Body.String()
	if strings.Contains(body, `class="arc"`) || strings.Contains(body, `class="tag"`) || strings.Contains(body, "From ") {
		t.Errorf("no minute, no arc or tag: %s", between(body, "<svg", "</svg>"))
	}
	for _, want := range []string{`<circle class="track"`, `<circle class="sat" cx="50" cy="4" r="3.8"/>`, `<progress value="0" max="3504" aria-label="Start of the episode"></progress>`, `<b>0:00</b>`, `<span>58:24</span>`} {
		if !strings.Contains(body, want) {
			t.Errorf("page lacks %q", want)
		}
	}
}

func TestSharePageEpisodeWithoutADurationHasADecorativeRing(t *testing.T) {
	h := shareSite(seeded(t, episodeShare()))
	for _, target := range []string{"/epiabc234", "/epiabc234?t=750"} {
		body := page(h, target, "").Body.String()
		if strings.Contains(body, `class="arc"`) || strings.Contains(body, `class="tag"`) || strings.Contains(body, "<progress") {
			t.Errorf("%s: without a duration nothing may be drawn at the minute", target)
		}
		if !strings.Contains(body, `<circle class="track"`) || !strings.Contains(body, `class="sat"`) {
			t.Errorf("%s: the decorative ring is missing", target)
		}
	}
	// The minute is still named in words, and the button keeps it.
	body := page(h, "/epiabc234?t=750", "").Body.String()
	if !strings.Contains(body, `<b>From 12:30</b>`) || !strings.Contains(body, `href="blackholecast://share/epiabc234?t=750"`) {
		t.Error("the minute of the link is lost")
	}
}

func TestSharePageMinuteLineIsLocalized(t *testing.T) {
	h := shareSite(seeded(t, timedEpisode(3504)))
	for lang, want := range map[string]string{"en": "From 12:30", "es": "Desde el 12:30", "ca": "Des del 12:30"} {
		body := page(h, "/epiabc234?t=750", lang).Body.String()
		if !strings.Contains(body, `<b>`+want+`</b>`) || !strings.Contains(body, `aria-label="`+want+`"`) {
			t.Errorf("%s: want %q: %s", lang, want, between(body, `<p class="kind">`, `</p>`))
		}
	}
	for lang, want := range map[string]string{"en": "Start of the episode", "es": "Inicio del episodio", "ca": "Inici de l&#39;episodi"} {
		if body := page(h, "/epiabc234", lang).Body.String(); !strings.Contains(body, `aria-label="`+want+`"`) {
			t.Errorf("%s: seek label %q missing", lang, want)
		}
	}
}

func TestSharePagePodcastRing(t *testing.T) {
	body := page(shareSite(seeded(t, podcastShare())), "/podabc234", "").Body.String()
	for _, want := range []string{`<circle class="dash"`, `<g class="orbit">`, `class="sat"`, `<p class="kind">Podcast</p>`} {
		if !strings.Contains(body, want) {
			t.Errorf("podcast page lacks %q", want)
		}
	}
	for _, bad := range []string{`class="arc"`, `class="pulse"`, "<progress", `class="live"`} {
		if strings.Contains(body, bad) {
			t.Errorf("podcast page has %q", bad)
		}
	}
	if !strings.Contains(body, `<div class="page podcast"`) {
		t.Errorf("state class: %s", between(body, `<div class="page`, `>`))
	}
}

func TestSharePageRadioIsAVinylWithAnOnAirPill(t *testing.T) {
	h := shareSite(seeded(t, radioShare()))
	for lang, want := range map[string]string{"en": "On air", "es": "En directo", "ca": "En directe"} {
		body := page(h, "/radabc234", lang).Body.String()
		if !strings.Contains(body, `<span class="live"><i></i>`+want+`</span>`) {
			t.Errorf("%s: no %q pill: %s", lang, want, between(body, `<p class="kind">`, `</p>`))
		}
		if !strings.Contains(body, `<div class="page radio"`) || !strings.Contains(body, `<circle class="pulse"`) {
			t.Errorf("%s: radio state missing", lang)
		}
		if strings.Contains(body, "<progress") || strings.Contains(body, "RSS") || strings.Contains(body, `class="tag"`) {
			t.Errorf("%s: radio page has episode or podcast parts", lang)
		}
	}
	css := page(h, "/static/share.css", "").Body.String()
	for _, want := range []string{".radio .disc { animation: spin", "repeating-radial-gradient", "prefers-reduced-motion: reduce"} {
		if !strings.Contains(css, want) {
			t.Errorf("css lacks %q", want)
		}
	}
	// The vinyl spins with CSS only: nothing may spin when the visitor asks for no motion.
	reduce := css[strings.Index(css, "prefers-reduced-motion: reduce"):]
	if !strings.Contains(reduce, ".radio .disc") || !strings.Contains(reduce, "animation: none") {
		t.Errorf("reduced motion does not stop the vinyl: %s", reduce)
	}
}

func TestSharePageHasTheBrandMarkAndTheAmberPrimaryAction(t *testing.T) {
	h := shareSite(seeded(t, episodeShare(), podcastShare(), radioShare()))
	for _, target := range []string{"/epiabc234", "/podabc234", "/radabc234", "/nosuchcode"} {
		body := page(h, target, "").Body.String()
		if !strings.Contains(body, `<svg class="mk" viewBox="0 0 100 100" aria-hidden="true"`) || !strings.Contains(body, `BlackholeCast</a></header>`) {
			t.Errorf("%s: no inline brand mark", target)
		}
		if !strings.Contains(body, `class="btn primary"`) {
			t.Errorf("%s: no primary action", target)
		}
	}
	css := page(h, "/static/share.css", "").Body.String()
	for _, want := range []string{"--corona: #ffb454", "--corona: #985000", "prefers-color-scheme: light", "Space Grotesk", ".actions { position: fixed", "@media (min-width: 900px)"} {
		if !strings.Contains(css, want) {
			t.Errorf("css lacks %q", want)
		}
	}
	if strings.Contains(css, "@container") {
		t.Error("the page uses media queries, not container queries")
	}
}

func TestSharePageHasNoInlineStyleOrScriptOnAnyState(t *testing.T) {
	h := shareSite(seeded(t, timedEpisode(3504), podcastShare(), radioShare()))
	for _, target := range []string{"/epiabc234", "/epiabc234?t=750", "/podabc234", "/radabc234", "/nosuchcode"} {
		rec := page(h, target, "es")
		body := rec.Body.String()
		for _, bad := range []string{" style=", "<style", "<script", "javascript:", "onload=", "onclick=", "@import"} {
			if strings.Contains(body, bad) {
				t.Errorf("%s has %q", target, bad)
			}
		}
		if rec.Header().Get("Set-Cookie") != "" {
			t.Errorf("%s sets a cookie", target)
		}
		for _, m := range regexp.MustCompile(`(?:src|href)="([^"]*)"`).FindAllStringSubmatch(body, -1) {
			u := m[1]
			if strings.Contains(u, "//") && !strings.HasPrefix(u, "blackholecast://share/") && !strings.HasPrefix(u, "https://blackholecast.com/") && !strings.HasPrefix(u, "https://feeds.example.com/") {
				t.Errorf("%s: unexpected URL %q", target, u)
			}
		}
	}
}

func TestSharePageCSPAllowsOnlyItsOwnFonts(t *testing.T) {
	h := shareSite(seeded(t, episodeShare()))
	for _, target := range []string{"/epiabc234", "/nosuchcode"} {
		csp := page(h, target, "").Header().Get("Content-Security-Policy")
		for _, want := range []string{"default-src 'none'", "font-src 'self'", "img-src 'self'", "style-src 'self'"} {
			if !strings.Contains(csp, want) {
				t.Errorf("%s: CSP %q lacks %q", target, csp, want)
			}
		}
		if strings.Contains(csp, "unsafe") || strings.Contains(csp, "http") || strings.Contains(csp, "script-src") {
			t.Errorf("%s: CSP %q is looser than it should be", target, csp)
		}
	}
}

func TestShareFontsAreServedFromTheHost(t *testing.T) {
	h := shareSite(seeded(t))
	for name, ctype := range map[string]string{
		"SpaceGrotesk-Bold.woff2":   "font/woff2",
		"SpaceGrotesk-Medium.woff2": "font/woff2",
		"OFL.txt":                   "text/plain; charset=utf-8",
	} {
		rec := page(h, "/static/fonts/"+name, "")
		if rec.Code != 200 || rec.Header().Get("Content-Type") != ctype || rec.Header().Get("X-Content-Type-Options") != "nosniff" ||
			!strings.Contains(rec.Header().Get("Cache-Control"), "max-age=") || rec.Header().Get("Set-Cookie") != "" {
			t.Errorf("%s: %d %v", name, rec.Code, rec.Header())
		}
		if strings.HasSuffix(name, ".woff2") && !bytes.HasPrefix(rec.Body.Bytes(), []byte("wOF2")) {
			t.Errorf("%s is not a woff2 file", name)
		}
		if name == "OFL.txt" && !strings.Contains(rec.Body.String(), "SIL OPEN FONT LICENSE") {
			t.Error("the licence text is not served")
		}
	}
	for _, bad := range []string{"/static/fonts/nope.woff2", "/static/fonts/..%2fshare.css", "/static/fonts/SpaceGrotesk-Bold.ttf", "/static/fonts/"} {
		if rec := page(h, bad, ""); rec.Code != 404 {
			t.Errorf("%s: %d, want 404", bad, rec.Code)
		}
	}
	// The stylesheet asks for both weights from the host and from nowhere else.
	css := page(h, "/static/share.css", "").Body.String()
	for _, want := range []string{`url("/static/fonts/SpaceGrotesk-Medium.woff2")`, `url("/static/fonts/SpaceGrotesk-Bold.woff2")`, "font-display: swap"} {
		if !strings.Contains(css, want) {
			t.Errorf("css lacks %q", want)
		}
	}
	if strings.Contains(css, "http") {
		t.Error("the stylesheet names a remote URL")
	}
}

func TestShareStylesheetHasTwelveTintPalettes(t *testing.T) {
	css := page(shareSite(seeded(t)), "/static/share.css", "").Body.String()
	for i := 0; i < 12; i++ {
		if !strings.Contains(css, `[data-tint="`+strconv.Itoa(i)+`"] { --t:`) {
			t.Errorf("no palette for tint %d", i)
		}
	}
	if strings.Contains(css, `[data-tint="12"]`) {
		t.Error("only 12 palettes")
	}
}

// ---- cover tint ----

func solidPNG(t *testing.T, c color.NRGBA) []byte {
	t.Helper()
	img := image.NewNRGBA(image.Rect(0, 0, 120, 120))
	for y := 0; y < 120; y++ {
		for x := 0; x < 120; x++ {
			img.Set(x, y, c)
		}
	}
	var b bytes.Buffer
	if err := png.Encode(&b, img); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

func tintOfPage(t *testing.T, h http.Handler, target string) string {
	t.Helper()
	return attr(t, page(h, target, "").Body.String(), `<div class="page [a-z]+" data-tint="(\d+)"`)
}

func TestSharePageTintIsTheDefaultBucketUntilTheCoverIsProcessed(t *testing.T) {
	noCover := podcastShare()
	noCover.ImageURL = ""
	h := shareSite(seeded(t, noCover, radioShare(), episodeShare()))
	a := tintOfPage(t, h, "/podabc234")
	if tintOfPage(t, h, "/radabc234") != a || tintOfPage(t, h, "/epiabc234") != a || tintOfPage(t, h, "/nosuchcode") != a {
		t.Errorf("the default cover has one fixed bucket, got %q", a)
	}
	// The BlackholeCast icon is amber: bucket 1 (30 degrees).
	if a != "1" {
		t.Errorf("default bucket = %q, want 1", a)
	}
}

func TestShareCoverProcessingStoresTheDominantHueAsTheTint(t *testing.T) {
	for name, tc := range map[string]struct {
		c    color.NRGBA
		want int
	}{
		"red":     {color.NRGBA{220, 30, 30, 255}, 0},
		"yellow":  {color.NRGBA{230, 220, 20, 255}, 2},
		"green":   {color.NRGBA{30, 200, 40, 255}, 4},
		"cyan":    {color.NRGBA{20, 210, 220, 255}, 6},
		"blue":    {color.NRGBA{30, 40, 220, 255}, 8},
		"magenta": {color.NRGBA{220, 30, 210, 255}, 10},
		"rose":    {color.NRGBA{230, 30, 110, 255}, 11},
		"grey":    {color.NRGBA{128, 128, 128, 255}, 1}, // no hue: the neutral (amber) bucket
		"black":   {color.NRGBA{5, 5, 5, 255}, 1},
	} {
		t.Run(name, func(t *testing.T) {
			body := solidPNG(t, tc.c)
			up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "image/png")
				w.Write(body)
			})
			s := podcastShare()
			s.ImageURL = up.srv.URL + "/c.png"
			f := seeded(t, s)
			h := shareSite(f, withTestImageClient())
			if rec := page(h, "/podabc234/cover", ""); rec.Code != 200 {
				t.Fatalf("cover: %d", rec.Code)
			}
			if got := tintOfPage(t, h, "/podabc234"); got != strconv.Itoa(tc.want) {
				t.Errorf("tint = %s, want %d", got, tc.want)
			}
			rec, err := f.GetShare(context.Background(), "podabc234")
			if err != nil || rec.Tint == nil || *rec.Tint != tc.want {
				t.Errorf("stored tint = %v (%v), want %d", rec.Tint, err, tc.want)
			}
		})
	}
}

func TestShareCoverTintFollowsTheDominantHueNotTheAverage(t *testing.T) {
	// A grey cover with a blue quarter: the blue is the dominant hue.
	img := image.NewNRGBA(image.Rect(0, 0, 120, 120))
	for y := 0; y < 120; y++ {
		for x := 0; x < 120; x++ {
			if x < 60 && y < 60 {
				img.Set(x, y, color.NRGBA{30, 40, 220, 255})
			} else {
				img.Set(x, y, color.NRGBA{120, 120, 120, 255})
			}
		}
	}
	var b bytes.Buffer
	if err := png.Encode(&b, img); err != nil {
		t.Fatal(err)
	}
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(b.Bytes()) })
	s := podcastShare()
	s.ImageURL = up.srv.URL + "/c.png"
	h := shareSite(seeded(t, s), withTestImageClient())
	page(h, "/podabc234/cover", "")
	if got := tintOfPage(t, h, "/podabc234"); got != "8" {
		t.Errorf("tint = %s, want 8", got)
	}
}

func TestShareDefaultCoverDoesNotStoreATint(t *testing.T) {
	f := seeded(t, radioShare()) // no cover URL: the default is served
	h := shareSite(f)
	if rec := page(h, "/radabc234/cover", ""); rec.Code != 200 {
		t.Fatalf("cover: %d", rec.Code)
	}
	if rec, _ := f.GetShare(context.Background(), "radabc234"); rec.Tint != nil {
		t.Errorf("a default cover must not write a tint: %d", *rec.Tint)
	}
}

func TestShareCoverTintIsWrittenOnceNotOnEveryRequest(t *testing.T) {
	body := solidPNG(t, color.NRGBA{30, 200, 40, 255})
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(body) })
	s := podcastShare()
	s.ImageURL = up.srv.URL + "/c.png"
	rs := &tintCounter{ShareStore: seeded(t, s)}
	h := shareSite(rs, withTestImageClient())
	for range 4 {
		page(h, "/podabc234/cover", "")
	}
	if rs.writes.Load() != 1 {
		t.Errorf("tint written %d times for 4 cover requests, want 1", rs.writes.Load())
	}
}

func TestShareCoverTintWriteFailureStillServesTheCover(t *testing.T) {
	body := solidPNG(t, color.NRGBA{30, 200, 40, 255})
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(body) })
	s := podcastShare()
	s.ImageURL = up.srv.URL + "/c.png"
	rs := &tintCounter{ShareStore: seeded(t, s), fail: true}
	h := shareSite(rs, withTestImageClient())
	rec := page(h, "/podabc234/cover", "")
	if rec.Code != 200 || !strings.HasPrefix(rec.Header().Get("Content-Type"), "image/") || rec.Header().Get("Cache-Control") != "public, max-age=86400" {
		t.Errorf("cover: %d %v", rec.Code, rec.Header())
	}
}

func TestShareRefreshWithAnotherCoverForgetsTheTint(t *testing.T) {
	f := seeded(t, podcastShare())
	if _, err := f.SetShareTint(context.Background(), "podabc234", podcastShare().ImageURL, 4); err != nil {
		t.Fatal(err)
	}
	h := shareSite(f)
	if got := tintOfPage(t, h, "/podabc234"); got != "4" {
		t.Fatalf("stored tint not used: %s", got)
	}
	again := podcastShare()
	again.ImageURL = "https://cdn.example.com/other.jpg"
	if _, _, err := f.UpsertShare(context.Background(), again, t0); err != nil {
		t.Fatal(err)
	}
	if got := tintOfPage(t, h, "/podabc234"); got == "4" {
		t.Errorf("the tint of the old cover survived: %s", got)
	}
}

// tintCounter counts (and can fail) the tint writes.
type tintCounter struct {
	store.ShareStore
	writes atomic.Int32
	fail   bool
}

func (c *tintCounter) SetShareTint(ctx context.Context, code, imageURL string, tint int) (bool, error) {
	c.writes.Add(1)
	if c.fail {
		return false, context.DeadlineExceeded
	}
	return c.ShareStore.SetShareTint(ctx, code, imageURL, tint)
}

// Concurrent first requests share one fetch (the origin is asked once), and
// only the request that fetched writes the tint: one write, not one per request.
func TestShareCoverConcurrentRequestsWriteTheTintOnce(t *testing.T) {
	body := solidPNG(t, color.NRGBA{30, 200, 40, 255})
	release := make(chan struct{})
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		<-release
		w.Write(body)
	})
	s := podcastShare()
	s.ImageURL = up.srv.URL + "/c.png"
	rs := &tintCounter{ShareStore: seeded(t, s)}
	h := shareSite(rs, withTestImageClient())
	var wg sync.WaitGroup
	for range 8 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if rec := page(h, "/podabc234/cover", ""); rec.Code != 200 {
				t.Errorf("cover: %d", rec.Code)
			}
		}()
	}
	time.Sleep(200 * time.Millisecond) // let every request join the one fetch
	close(release)
	wg.Wait()
	if up.hits.Load() != 1 || rs.writes.Load() != 1 {
		t.Errorf("origin hits = %d, tint writes = %d, want 1 and 1", up.hits.Load(), rs.writes.Load())
	}
	if got := tintOfPage(t, h, "/podabc234"); got != "4" {
		t.Errorf("tint = %s, want 4", got)
	}
}

// A refresh that replaces the cover while the old cover is being fetched: the
// old fetch's bucket must not land on the new record.
func TestShareCoverFetchedBeforeARefreshDoesNotTintTheNewCover(t *testing.T) {
	body := solidPNG(t, color.NRGBA{30, 200, 40, 255})
	started, release := make(chan struct{}), make(chan struct{})
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		close(started)
		<-release
		w.Write(body)
	})
	s := podcastShare()
	s.ImageURL = up.srv.URL + "/old.png"
	f := seeded(t, s)
	h := shareSite(f, withTestImageClient())
	done := make(chan struct{})
	go func() {
		defer close(done)
		page(h, "/podabc234/cover", "")
	}()
	<-started
	again := s
	again.ImageURL = "https://cdn.example.com/new.jpg"
	if _, _, err := f.UpsertShare(context.Background(), again, t0); err != nil {
		t.Fatal(err)
	}
	close(release)
	<-done
	rec, err := f.GetShare(context.Background(), "podabc234")
	if err != nil || rec.ImageURL != again.ImageURL || rec.Tint != nil {
		t.Errorf("new record: url=%s tint=%v err=%v; the old cover's tint must not be stored", rec.ImageURL, rec.Tint, err)
	}
}

// A podcast and its episode often share one cover URL: the cover is fetched
// once, and each record still gets its tint.
func TestShareRecordsSharingACoverURLAreEachTinted(t *testing.T) {
	body := solidPNG(t, color.NRGBA{30, 200, 40, 255})
	up := newUpstream(t, func(w http.ResponseWriter, r *http.Request) { w.Write(body) })
	pod, ep := podcastShare(), episodeShare()
	pod.ImageURL, ep.ImageURL = up.srv.URL+"/c.png", up.srv.URL+"/c.png"
	rs := &tintCounter{ShareStore: seeded(t, pod, ep)}
	h := shareSite(rs, withTestImageClient())
	for _, target := range []string{"/podabc234/cover", "/epiabc234/cover", "/podabc234/cover", "/epiabc234/cover"} {
		page(h, target, "")
	}
	if up.hits.Load() != 1 || rs.writes.Load() != 2 {
		t.Errorf("origin hits = %d, tint writes = %d, want 1 and 2", up.hits.Load(), rs.writes.Load())
	}
	for _, target := range []string{"/podabc234", "/epiabc234"} {
		if got := tintOfPage(t, h, target); got != "4" {
			t.Errorf("%s tint = %s, want 4", target, got)
		}
	}
}
