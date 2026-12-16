package radiobrowser_test

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/radiobrowser"
)

// upstream is a fake radio-browser server that records every request.
type upstream struct {
	*httptest.Server
	mu    sync.Mutex
	paths []string // path?query
	uas   []string
}

func newUpstream(t *testing.T, h http.HandlerFunc) *upstream {
	t.Helper()
	u := &upstream{}
	u.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		u.mu.Lock()
		u.paths = append(u.paths, r.URL.RequestURI())
		u.uas = append(u.uas, r.UserAgent())
		u.mu.Unlock()
		h(w, r)
	}))
	t.Cleanup(u.Close)
	return u
}

func (u *upstream) calls() int { u.mu.Lock(); defer u.mu.Unlock(); return len(u.paths) }

func serve(body string) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(body))
	}
}

func fail(code int) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) { http.Error(w, "nope", code) }
}

func hang(release <-chan struct{}) http.HandlerFunc {
	return func(_ http.ResponseWriter, r *http.Request) {
		select {
		case <-release:
		case <-r.Context().Done():
		}
	}
}

const full = `{"stationuuid":"u-1","name":" Radio Uno ","url":"http://old.example/play.pls","url_resolved":"http://a.example/live",
 "homepage":"https://uno.example/","favicon":"https://uno.example/logo.png","tags":"News, talk,news,","countrycode":"es",
 "language":"catalan","languagecodes":"ca,es","codec":"AAC","bitrate":96,"hls":1,"lastcheckok":1,"clickcount":10}`

func ctx(t *testing.T) context.Context {
	c, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	t.Cleanup(cancel)
	return c
}

func TestSearchSendsParamsAndUserAgentAndMapsStation(t *testing.T) {
	u := newUpstream(t, serve("["+full+"]"))
	c := radiobrowser.New(radiobrowser.WithBaseURLs(u.URL), radiobrowser.WithUserAgent("BlackholeCast-Server/1.2.3"))
	got, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "ràdio uno", CountryCode: "ES", Language: "catalan", Tag: "news", Limit: 40})
	if err != nil {
		t.Fatal(err)
	}
	if len(u.paths) != 1 || !strings.HasPrefix(u.paths[0], "/json/stations/search?") || u.uas[0] != "BlackholeCast-Server/1.2.3" {
		t.Fatalf("request = %v %v", u.paths, u.uas)
	}
	q := mustQuery(t, u.paths[0])
	for k, want := range map[string]string{"name": "ràdio uno", "countrycode": "ES", "language": "catalan", "tag": "news",
		"limit": "40", "hidebroken": "true", "order": "clickcount", "reverse": "true"} {
		if q.Get(k) != want {
			t.Errorf("query %s = %q, want %q", k, q.Get(k), want)
		}
	}
	want := []radiobrowser.Station{{
		ID: "u-1", Name: "Radio Uno", StreamURL: "http://a.example/live",
		Homepage: sp("https://uno.example/"), Favicon: sp("https://uno.example/logo.png"), CountryCode: sp("ES"),
		Languages: []string{"ca", "es"}, Tags: []string{"news", "talk"}, Codec: sp("AAC"), Bitrate: ip(96), HLS: true,
	}}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("stations = %+v\nwant      %+v", got, want)
	}
}

func TestSearchOmitsEmptyFilters(t *testing.T) {
	u := newUpstream(t, serve("[]"))
	c := radiobrowser.New(radiobrowser.WithBaseURLs(u.URL))
	got, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5})
	if err != nil || len(got) != 0 {
		t.Fatalf("got %v, %v", got, err)
	}
	q := mustQuery(t, u.paths[0])
	for _, k := range []string{"countrycode", "language", "tag"} {
		if _, ok := q[k]; ok {
			t.Errorf("empty filter %s was sent", k)
		}
	}
}

func TestStationsWhoseLastCheckFailedAreDropped(t *testing.T) {
	body := `[` + strings.Replace(full, `"lastcheckok":1`, `"lastcheckok":0`, 1) + `,` +
		strings.Replace(strings.Replace(full, `"u-1"`, `"u-2"`, 1), `"lastcheckok":1`, `"lastcheckok":1`, 1) + `]`
	c := radiobrowser.New(radiobrowser.WithBaseURLs(newUpstream(t, serve(body)).URL))
	got, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5})
	if err != nil || len(got) != 1 || got[0].ID != "u-2" {
		t.Fatalf("got %+v, %v; want only u-2", got, err)
	}
}

func TestNonHTTPStreamURLsAreDropped(t *testing.T) {
	var parts []string
	for i, bad := range []string{"rtsp://a.example/live", "mms://a.example/live", "ftp://a.example/x", "file:///etc/passwd",
		"javascript:alert(1)", "//a.example/live", "", "https://user:pw@a.example/live", "http://"} {
		s := strings.Replace(full, `"u-1"`, `"bad-`+string(rune('a'+i))+`"`, 1)
		s = strings.Replace(s, `"url_resolved":"http://a.example/live"`, `"url_resolved":"`+bad+`"`, 1)
		s = strings.Replace(s, `"url":"http://old.example/play.pls"`, `"url":"`+bad+`"`, 1)
		parts = append(parts, s)
	}
	c := radiobrowser.New(radiobrowser.WithBaseURLs(newUpstream(t, serve("["+strings.Join(parts, ",")+"]")).URL))
	got, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5})
	if err != nil || len(got) != 0 {
		t.Fatalf("got %+v, %v; want none", got, err)
	}
}

func TestStreamPrefersHTTPSOfTheOffers(t *testing.T) {
	for name, tc := range map[string]struct{ resolved, original, want string }{
		"resolved https":                {"https://r.example/s", "http://o.example/s", "https://r.example/s"},
		"original https, resolved http": {"http://r.example/s", "https://o.example/s.pls", "https://o.example/s.pls"},
		"only http":                     {"http://r.example/s", "http://o.example/s", "http://r.example/s"},
		"resolved empty":                {"", "http://o.example/s", "http://o.example/s"},
	} {
		t.Run(name, func(t *testing.T) {
			s := strings.Replace(full, `"url_resolved":"http://a.example/live"`, `"url_resolved":"`+tc.resolved+`"`, 1)
			s = strings.Replace(s, `"url":"http://old.example/play.pls"`, `"url":"`+tc.original+`"`, 1)
			c := radiobrowser.New(radiobrowser.WithBaseURLs(newUpstream(t, serve("["+s+"]")).URL))
			got, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5})
			if err != nil || len(got) != 1 || got[0].StreamURL != tc.want {
				t.Fatalf("got %+v, %v; want stream %s", got, err, tc.want)
			}
		})
	}
}

func TestFaviconIsHTTPSOnlyAndOtherFieldsAreNullWhenUnusable(t *testing.T) {
	s := strings.Replace(full, `"favicon":"https://uno.example/logo.png"`, `"favicon":"http://uno.example/logo.png"`, 1)
	s = strings.Replace(s, `"homepage":"https://uno.example/"`, `"homepage":"javascript:alert(1)"`, 1)
	s = strings.Replace(s, `"countrycode":"es"`, `"countrycode":""`, 1)
	s = strings.Replace(s, `"codec":"AAC"`, `"codec":"UNKNOWN"`, 1)
	s = strings.Replace(s, `"bitrate":96`, `"bitrate":128000`, 1)
	s = strings.Replace(s, `"languagecodes":"ca,es"`, `"languagecodes":""`, 1)
	c := radiobrowser.New(radiobrowser.WithBaseURLs(newUpstream(t, serve("["+s+"]")).URL))
	got, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5})
	if err != nil || len(got) != 1 {
		t.Fatalf("got %+v, %v", got, err)
	}
	st := got[0]
	if st.Favicon != nil || st.Homepage != nil || st.CountryCode != nil || st.Codec != nil || st.Bitrate != nil {
		t.Errorf("want null favicon, homepage, country, codec and bitrate: %+v", st)
	}
	if !reflect.DeepEqual(st.Languages, []string{"catalan"}) {
		t.Errorf("languages = %v, want the names when there are no codes", st.Languages)
	}
}

func TestPopularAsksTheCountryRanking(t *testing.T) {
	u := newUpstream(t, serve("["+full+"]"))
	c := radiobrowser.New(radiobrowser.WithBaseURLs(u.URL))
	got, err := c.Popular(ctx(t), "ES", 100)
	if err != nil || len(got) != 1 {
		t.Fatalf("got %+v, %v", got, err)
	}
	q := mustQuery(t, u.paths[0])
	if !strings.HasPrefix(u.paths[0], "/json/stations/search?") || q.Get("countrycode") != "ES" || q.Get("order") != "clickcount" ||
		q.Get("reverse") != "true" || q.Get("hidebroken") != "true" || q.Get("limit") != "100" || q.Has("name") {
		t.Errorf("request = %s", u.paths[0])
	}
}

func TestByID(t *testing.T) {
	u := newUpstream(t, serve("["+full+"]"))
	c := radiobrowser.New(radiobrowser.WithBaseURLs(u.URL))
	st, err := c.ByID(ctx(t), "u-1")
	if err != nil || st.ID != "u-1" || u.paths[0] != "/json/stations/byuuid/u-1" {
		t.Fatalf("got %+v, %v, %v", st, err, u.paths)
	}
	for name, body := range map[string]string{
		"unknown":    "[]",
		"check fail": "[" + strings.Replace(full, `"lastcheckok":1`, `"lastcheckok":0`, 1) + "]",
	} {
		t.Run(name, func(t *testing.T) {
			c := radiobrowser.New(radiobrowser.WithBaseURLs(newUpstream(t, serve(body)).URL))
			if _, err := c.ByID(ctx(t), "u-1"); !errors.Is(err, radiobrowser.ErrNotFound) {
				t.Errorf("err = %v, want ErrNotFound", err)
			}
		})
	}
}

func TestFailsOverToTheNextServer(t *testing.T) {
	for name, first := range map[string]func(*testing.T) *upstream{
		"status 500": func(t *testing.T) *upstream { return newUpstream(t, fail(500)) },
		"bad body":   func(t *testing.T) *upstream { return newUpstream(t, serve("not json")) },
		"not a list": func(t *testing.T) *upstream { return newUpstream(t, serve(`{"error":"x"}`)) },
		"null":       func(t *testing.T) *upstream { return newUpstream(t, serve(`null`)) },
		"redirect": func(t *testing.T) *upstream {
			return newUpstream(t, func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "http://127.0.0.1:1/", 302) })
		},
		"timeout": func(t *testing.T) *upstream {
			release := make(chan struct{})
			t.Cleanup(func() { close(release) })
			return newUpstream(t, hang(release))
		},
		"down": func(t *testing.T) *upstream {
			u := newUpstream(t, serve("[]"))
			u.Close()
			return u
		},
	} {
		t.Run(name, func(t *testing.T) {
			a := first(t)
			b := newUpstream(t, serve("["+full+"]"))
			c := radiobrowser.New(radiobrowser.WithBaseURLs(a.URL, b.URL), radiobrowser.WithTimeout(100*time.Millisecond))
			got, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5})
			if err != nil || len(got) != 1 {
				t.Fatalf("got %+v, %v; want the second server's answer", got, err)
			}
			if b.calls() != 1 {
				t.Errorf("second server calls = %d, want 1", b.calls())
			}
		})
	}
}

func TestRemembersTheServerThatAnswered(t *testing.T) {
	a := newUpstream(t, fail(500))
	b := newUpstream(t, serve("[]"))
	c := radiobrowser.New(radiobrowser.WithBaseURLs(a.URL, b.URL))
	for i := 0; i < 3; i++ {
		if _, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5}); err != nil {
			t.Fatal(err)
		}
	}
	if a.calls() != 1 || b.calls() != 3 {
		t.Errorf("calls = %d and %d, want the broken server asked once and the good one every time", a.calls(), b.calls())
	}
}

func TestAllServersFailingIsOneCategorizedError(t *testing.T) {
	a, b := newUpstream(t, fail(503)), newUpstream(t, fail(500))
	c := radiobrowser.New(radiobrowser.WithBaseURLs(a.URL, b.URL))
	_, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "secret query", Limit: 5})
	var re *radiobrowser.Error
	if !errors.Is(err, radiobrowser.ErrUpstream) || !errors.As(err, &re) || re.Category() != "status 500" {
		t.Fatalf("err = %v, want upstream error with the last category", err)
	}
	if strings.Contains(err.Error(), "secret") || strings.Contains(err.Error(), a.URL) {
		t.Errorf("error leaks query or server: %v", err)
	}
}

func TestTriesAtMostThreeServers(t *testing.T) {
	var ups []*upstream
	var urls []string
	for i := 0; i < 5; i++ {
		u := newUpstream(t, fail(500))
		ups, urls = append(ups, u), append(urls, u.URL)
	}
	c := radiobrowser.New(radiobrowser.WithBaseURLs(urls...))
	if _, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5}); err == nil {
		t.Fatal("want an error")
	}
	total := 0
	for _, u := range ups {
		total += u.calls()
	}
	if total != 3 {
		t.Errorf("upstream calls = %d, want 3", total)
	}
}

func TestTimeoutCategory(t *testing.T) {
	release := make(chan struct{})
	t.Cleanup(func() { close(release) })
	c := radiobrowser.New(radiobrowser.WithBaseURLs(newUpstream(t, hang(release)).URL), radiobrowser.WithTimeout(50*time.Millisecond))
	_, err := c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5})
	var re *radiobrowser.Error
	if !errors.As(err, &re) || re.Category() != "timeout" {
		t.Fatalf("err = %v, want category timeout", err)
	}
}

func TestCallerLeavingStopsTheFailover(t *testing.T) {
	a := newUpstream(t, fail(500))
	b := newUpstream(t, serve("[]"))
	c := radiobrowser.New(radiobrowser.WithBaseURLs(a.URL, b.URL))
	cx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := c.Search(cx, radiobrowser.SearchParams{Name: "x", Limit: 5}); !errors.Is(err, context.Canceled) {
		t.Errorf("err = %v, want context.Canceled", err)
	}
	if a.calls()+b.calls() != 0 {
		t.Errorf("a canceled caller still reached upstream")
	}
}

func TestOnlyReadEndpointsAreEverCalled(t *testing.T) {
	u := newUpstream(t, serve("["+full+"]"))
	c := radiobrowser.New(radiobrowser.WithBaseURLs(u.URL))
	_, _ = c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5})
	_, _ = c.Popular(ctx(t), "ES", 10)
	_, _ = c.ByID(ctx(t), "u-1")
	for _, p := range u.paths {
		if !strings.HasPrefix(p, "/json/stations/search?") && !strings.HasPrefix(p, "/json/stations/byuuid/") {
			t.Errorf("unexpected upstream path %s", p)
		}
		// /json/url/<uuid> registers a click (a listen) and /json/vote/<uuid> a vote.
		path, _, _ := strings.Cut(p, "?")
		if strings.HasPrefix(path, "/json/url/") || strings.Contains(path, "vote") || strings.Contains(path, "click") {
			t.Errorf("listening data endpoint called: %s", p)
		}
	}
}

func TestServerDiscoveryIsCachedAndRefreshed(t *testing.T) {
	now := time.Date(2026, 12, 16, 12, 0, 0, 0, time.UTC)
	var mu sync.Mutex
	lookups := 0
	c := radiobrowser.New(
		radiobrowser.WithClock(func() time.Time { mu.Lock(); defer mu.Unlock(); return now }),
		radiobrowser.WithResolver(func(context.Context) ([]string, error) {
			mu.Lock()
			defer mu.Unlock()
			lookups++
			return []string{"a.invalid", "b.invalid"}, nil // never reachable: only the lookups are counted
		}),
		radiobrowser.WithTimeout(time.Second),
	)
	ask := func() { _, _ = c.Search(ctx(t), radiobrowser.SearchParams{Name: "x", Limit: 5}) }
	ask()
	ask()
	if lookups != 1 {
		t.Fatalf("lookups = %d, want 1 within the hour", lookups)
	}
	mu.Lock()
	now = now.Add(61 * time.Minute)
	mu.Unlock()
	ask()
	if lookups != 2 {
		t.Errorf("lookups = %d, want a refresh after the hour", lookups)
	}
}

func TestLanguageHelpers(t *testing.T) {
	if got := radiobrowser.LanguageName("CA"); got != "catalan" {
		t.Errorf("LanguageName(CA) = %q", got)
	}
	if got := radiobrowser.LanguageName("Klingon"); got != "klingon" {
		t.Errorf("LanguageName(Klingon) = %q", got)
	}
	for _, tc := range []struct {
		langs []string
		code  string
		want  bool
	}{
		{[]string{"ca", "es"}, "ca", true},
		{[]string{"catalán"}, "ca", true},
		{[]string{"castellano", "español"}, "es", true},
		{[]string{"spanish"}, "es", true},
		{[]string{"english"}, "es", false},
		{[]string{}, "es", false},
		{[]string{"klingon"}, "klingon", true},
		{[]string{"ca"}, "catalan", true}, // a language name matches the stored code
		{[]string{"catalán"}, "Catalan", true},
		{[]string{"fr"}, "catalan", false},
	} {
		if got := radiobrowser.HasLanguage(tc.langs, tc.code); got != tc.want {
			t.Errorf("HasLanguage(%v, %s) = %v, want %v", tc.langs, tc.code, got, tc.want)
		}
	}
}

func sp(s string) *string { return &s }
func ip(i int) *int       { return &i }
