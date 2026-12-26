package httpapi_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/podcastindex"
)

type fakeDiscoverer struct {
	mu    sync.Mutex
	calls map[string]int
	err   error
	gate  chan struct{} // when set, every call waits for it to close

	langs []string
	cat   string
	max   int
	guid  string
	q     string

	trending []podcastindex.DiscoverPodcast
	newShows []podcastindex.DiscoverPodcast
	cats     []podcastindex.Category
	byGUID   *podcastindex.DiscoverPodcast // nil: ErrNotFound

	byFeedURL    map[string]*podcastindex.DiscoverPodcast // missing: ErrNotFound
	byFeedURLErr map[string]error                         // per feed URL, over byFeedURL
	persons      []podcastindex.PersonEpisode
}

func (f *fakeDiscoverer) enter(name string) error {
	f.mu.Lock()
	if f.calls == nil {
		f.calls = map[string]int{}
	}
	f.calls[name]++
	gate, err := f.gate, f.err
	f.mu.Unlock()
	if gate != nil {
		<-gate
	}
	return err
}

func (f *fakeDiscoverer) count(name string) int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.calls[name]
}

func (f *fakeDiscoverer) total() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	n := 0
	for _, c := range f.calls {
		n += c
	}
	return n
}

func (f *fakeDiscoverer) setErr(err error)        { f.mu.Lock(); f.err = err; f.mu.Unlock() }
func (f *fakeDiscoverer) setGate(g chan struct{}) { f.mu.Lock(); f.gate = g; f.mu.Unlock() }

// syncBuffer is a log sink safe to read while background fetches write.
type syncBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuffer) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}
func (s *syncBuffer) String() string       { s.mu.Lock(); defer s.mu.Unlock(); return s.b.String() }
func (s *syncBuffer) count(sub string) int { return strings.Count(s.String(), sub) }

func newSyncLogger() (*slog.Logger, *syncBuffer) {
	buf := &syncBuffer{}
	return slog.New(slog.NewTextHandler(buf, &slog.HandlerOptions{Level: slog.LevelDebug})), buf
}

// eventually polls cond (background fetches finish on their own goroutine).
func eventually(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s", what)
		}
		time.Sleep(time.Millisecond)
	}
}

func (f *fakeDiscoverer) Trending(_ context.Context, langs []string, cat string, max int) ([]podcastindex.DiscoverPodcast, error) {
	err := f.enter("trending")
	f.mu.Lock()
	f.langs, f.cat, f.max = langs, cat, max
	f.mu.Unlock()
	return f.trending, err
}

func (f *fakeDiscoverer) NewShows(_ context.Context, langs []string, max int) ([]podcastindex.DiscoverPodcast, error) {
	err := f.enter("newshows")
	f.mu.Lock()
	f.langs, f.max = langs, max
	f.mu.Unlock()
	return f.newShows, err
}

func (f *fakeDiscoverer) Categories(context.Context) ([]podcastindex.Category, error) {
	err := f.enter("categories")
	return f.cats, err
}

func (f *fakeDiscoverer) PodcastByGUID(_ context.Context, guid string) (*podcastindex.DiscoverPodcast, error) {
	err := f.enter("byguid")
	f.mu.Lock()
	f.guid = guid
	f.mu.Unlock()
	if err != nil {
		return nil, err
	}
	if f.byGUID == nil {
		return nil, podcastindex.ErrNotFound
	}
	return f.byGUID, nil
}

func (f *fakeDiscoverer) PodcastByFeedURL(_ context.Context, feedURL string) (*podcastindex.DiscoverPodcast, error) {
	if err := f.enter("byfeedurl"); err != nil {
		return nil, err
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.byFeedURLErr[feedURL]; err != nil {
		return nil, err
	}
	if p := f.byFeedURL[feedURL]; p != nil {
		return p, nil
	}
	return nil, podcastindex.ErrNotFound
}

func (f *fakeDiscoverer) SearchByPerson(_ context.Context, q string, max int) ([]podcastindex.PersonEpisode, error) {
	err := f.enter("byperson")
	f.mu.Lock()
	f.q, f.max = q, max
	f.mu.Unlock()
	return f.persons, err
}

var errUpstream429 = errors.New("podcastindex: upstream failure: status 429")

func newDiscoverHandler(f *fakeDiscoverer, clock *testClock, opts ...httpapi.Option) http.Handler {
	all := append([]httpapi.Option{httpapi.WithDiscoverer(f), httpapi.WithClock(clock.now)}, opts...)
	return httpapi.NewHandler(all...)
}

const (
	trendingURL   = "/v1/discover/trending"
	categoriesURL = "/v1/discover/categories"
	newShowsURL   = "/v1/discover/newshows"
	byGUIDURL     = "/v1/podcasts/byguid?guid=g-1"
	byPersonURL   = "/v1/discover/byperson?q=Ana+Ruiz"
	homeURL       = "/v1/discover/home?lang=fr" // no curated list: one upstream call
)

var allDiscoverURLs = []string{trendingURL, categoriesURL, newShowsURL, byGUIDURL, byPersonURL, homeURL}

func TestTrendingMapsParamsAndResponse(t *testing.T) {
	f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{{
		FeedURL: "https://a/feed", Title: "A", Author: ptr("Au"), Artwork: ptr("https://art"), Language: ptr("es"),
		Categories: []podcastindex.Category{{ID: 62, Name: "History"}}, PodcastGUID: ptr("g-1"), TrendScore: ptr(58.0),
	}, {FeedURL: "https://b/feed", Title: "B", Categories: []podcastindex.Category{}}}}
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), trendingURL+"?lang=ES,ca,es&cat=62&max=12", "")
	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	want := `{"podcasts":[{"feedUrl":"https://a/feed","title":"A","author":"Au","artwork":"https://art","language":"es","categories":[{"id":62,"name":"History"}],"podcastGuid":"g-1","trendScore":58},` +
		`{"feedUrl":"https://b/feed","title":"B","author":null,"artwork":null,"language":null,"categories":[],"podcastGuid":null,"trendScore":null}]}`
	if got := strings.TrimSpace(rec.Body.String()); got != want {
		t.Fatalf("body = %s\nwant   %s", got, want)
	}
	if strings.Join(f.langs, ",") != "ca,es" || f.cat != "62" || f.max != 12 {
		t.Errorf("upstream args = %v %q %d, want sorted deduplicated lowercase langs", f.langs, f.cat, f.max)
	}
	if rec.Header().Get("X-Cache") != "" {
		t.Error("fresh answer marked stale")
	}
}

func TestTrendingDefaultsAndEmptyIsEmptyArray(t *testing.T) {
	f := &fakeDiscoverer{}
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), trendingURL+"?lang=&cat=", "")
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != `{"podcasts":[]}` {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
	if len(f.langs) != 0 || f.cat != "" || f.max != 30 {
		t.Errorf("upstream args = %v %q %d", f.langs, f.cat, f.max)
	}
}

func TestNewShowsMapsParamsAndResponse(t *testing.T) {
	f := &fakeDiscoverer{newShows: []podcastindex.DiscoverPodcast{{
		FeedURL: "https://a/feed", Title: "A", Author: ptr("Au"), Artwork: ptr("https://art"), Language: ptr("es"),
		Categories: []podcastindex.Category{},
	}}}
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), newShowsURL+"?lang=ES,ca,es&max=12", "")
	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	want := `{"podcasts":[{"feedUrl":"https://a/feed","title":"A","author":"Au","artwork":"https://art","language":"es","categories":[],"podcastGuid":null,"trendScore":null}]}`
	if got := strings.TrimSpace(rec.Body.String()); got != want {
		t.Fatalf("body = %s\nwant   %s", got, want)
	}
	if strings.Join(f.langs, ",") != "ca,es" || f.max != 12 {
		t.Errorf("upstream args = %v %d, want sorted deduplicated lowercase langs", f.langs, f.max)
	}
	if rec.Header().Get("X-Cache") != "" {
		t.Error("fresh answer marked stale")
	}
}

func TestNewShowsDefaultsAndEmptyIsEmptyArray(t *testing.T) {
	f := &fakeDiscoverer{}
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), newShowsURL+"?lang=", "")
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != `{"podcasts":[]}` {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
	if len(f.langs) != 0 || f.max != 30 {
		t.Errorf("upstream args = %v %d", f.langs, f.max)
	}
}

func TestNewShowsValidation(t *testing.T) {
	for name, target := range map[string]string{
		"lang 4 entries": newShowsURL + "?lang=en,es,ca,fr",
		"lang region":    newShowsURL + "?lang=en-US",
		"lang repeated":  newShowsURL + "?lang=en&lang=es",
		"max zero":       newShowsURL + "?max=0",
		"max 51":         newShowsURL + "?max=51",
		"max text":       newShowsURL + "?max=abc",
		"max repeated":   newShowsURL + "?max=1&max=2",
		"bad escape":     newShowsURL + "?lang=%zz",
	} {
		t.Run(name, func(t *testing.T) {
			f := &fakeDiscoverer{}
			rec := do(newDiscoverHandler(f, &testClock{t: t0}), target, "")
			if rec.Code != 400 || errorCode(t, rec) != "invalid_request" {
				t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
			}
			if f.total() != 0 {
				t.Error("upstream called for invalid request")
			}
		})
	}
}

func TestNewShowsIsNotCappedByTheHighCardinalityShare(t *testing.T) {
	f := &fakeDiscoverer{}
	h := newDiscoverHandler(f, &testClock{t: t0}, httpapi.WithRateLimit(1000, time.Minute))
	codes := fillSlots(t, h, f, 6) // byperson's whole share
	shows := make(chan int, 1)
	go func() { shows <- do(h, newShowsURL+"?lang=es", "").Code }()
	eventually(t, "newshows fetch to start", func() bool { return f.count("newshows") == 1 })
	close(f.gate)
	if c := <-shows; c != 200 {
		t.Errorf("newshows status = %d, want 200 with every capped place taken", c)
	}
	for i := 0; i < 6; i++ {
		<-codes
	}
}

func TestCategoriesResponse(t *testing.T) {
	f := &fakeDiscoverer{cats: []podcastindex.Category{{ID: 1, Name: "Arts"}, {ID: 2, Name: "Books"}}}
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), categoriesURL, "")
	want := `{"categories":[{"id":1,"name":"Arts"},{"id":2,"name":"Books"}]}`
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != want {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
}

func TestByGUIDFoundAndNotFound(t *testing.T) {
	f := &fakeDiscoverer{byGUID: &podcastindex.DiscoverPodcast{FeedURL: "https://a/feed", Title: "A", Categories: []podcastindex.Category{}, PodcastGUID: ptr("g-1")}}
	h := newDiscoverHandler(f, &testClock{t: t0})
	rec := do(h, "/v1/podcasts/byguid?guid=+g-1+", "")
	want := `{"feedUrl":"https://a/feed","title":"A","author":null,"artwork":null,"language":null,"categories":[],"podcastGuid":"g-1","trendScore":null}`
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != want {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
	if f.guid != "g-1" {
		t.Errorf("upstream guid = %q, want trimmed", f.guid)
	}

	f2 := &fakeDiscoverer{}
	rec = do(newDiscoverHandler(f2, &testClock{t: t0}), byGUIDURL, "")
	if rec.Code != 404 || errorCode(t, rec) != "not_found" {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
}

func TestByPersonTrimmedResponse(t *testing.T) {
	f := &fakeDiscoverer{persons: []podcastindex.PersonEpisode{
		{GUID: "e1", Title: "Ep1", EnclosureURL: ptr("https://e/1.mp3"), DatePublished: ptr(int64(1700000000)), DurationSeconds: ptr(600), FeedID: 42, FeedTitle: ptr("Show"), FeedURL: ptr("https://show/feed"), FeedImage: ptr("https://fi"), FeedLanguage: ptr("es")},
		{GUID: "e2", Title: "Ep2", FeedID: 42, FeedTitle: ptr("Show")},
		{GUID: "e3", Title: "Ep3", FeedID: 7},
	}}
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), byPersonURL, "")
	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	var got struct {
		Podcasts []map[string]any
		Episodes []map[string]any
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if len(got.Episodes) != 3 || len(got.Podcasts) != 2 {
		t.Fatalf("episodes = %d podcasts = %d: %s", len(got.Episodes), len(got.Podcasts), rec.Body)
	}
	p := got.Podcasts[0]
	if p["feedId"] != float64(42) || p["title"] != "Show" || p["feedUrl"] != "https://show/feed" || p["imageUrl"] != "https://fi" || p["language"] != "es" {
		t.Errorf("podcast 0 = %v", p)
	}
	if got.Podcasts[1]["feedId"] != float64(7) || got.Podcasts[1]["feedUrl"] != nil {
		t.Errorf("podcast 1 = %v", got.Podcasts[1])
	}
	e := got.Episodes[0]
	if e["guid"] != "e1" || e["enclosureUrl"] != "https://e/1.mp3" || e["datePublished"] != float64(1700000000) || e["durationSeconds"] != float64(600) || e["feedId"] != float64(42) {
		t.Errorf("episode 0 = %v", e)
	}
	if f.q != "Ana Ruiz" || f.max != 30 {
		t.Errorf("upstream args = %q %d", f.q, f.max)
	}
}

func TestByPersonEmptyIsEmptyArrays(t *testing.T) {
	rec := do(newDiscoverHandler(&fakeDiscoverer{}, &testClock{t: t0}), byPersonURL, "")
	if got := strings.TrimSpace(rec.Body.String()); got != `{"podcasts":[],"episodes":[]}` {
		t.Fatalf("body = %s", got)
	}
}

func TestDiscoverValidation(t *testing.T) {
	cases := map[string]string{
		"lang 4 entries":   trendingURL + "?lang=en,es,ca,fr",
		"lang region":      trendingURL + "?lang=en-US",
		"lang digits":      trendingURL + "?lang=e1",
		"lang empty item":  trendingURL + "?lang=en,,es",
		"lang repeated":    trendingURL + "?lang=en&lang=es",
		"cat text":         trendingURL + "?cat=history",
		"cat negative":     trendingURL + "?cat=-1",
		"cat repeated":     trendingURL + "?cat=1&cat=2",
		"max zero":         trendingURL + "?max=0",
		"max 51":           trendingURL + "?max=51",
		"max text":         trendingURL + "?max=abc",
		"max empty":        trendingURL + "?max=",
		"max repeated":     trendingURL + "?max=1&max=2",
		"trending bad esc": trendingURL + "?lang=%zz",
		"guid missing":     "/v1/podcasts/byguid",
		"guid blank":       "/v1/podcasts/byguid?guid=+",
		"guid 201":         "/v1/podcasts/byguid?guid=" + strings.Repeat("a", 201),
		"guid inner space": "/v1/podcasts/byguid?guid=a+b",
		"guid control":     "/v1/podcasts/byguid?guid=a%00b",
		"guid repeated":    "/v1/podcasts/byguid?guid=a&guid=b",
		"person missing":   "/v1/discover/byperson",
		"person blank":     "/v1/discover/byperson?q=+++",
		"person 201":       "/v1/discover/byperson?q=" + strings.Repeat("a", 201),
		"person 201 runes": "/v1/discover/byperson?q=" + strings.Repeat("%C3%B1", 201),
		"person repeated":  "/v1/discover/byperson?q=a&q=b",
		"categories junk":  categoriesURL + "?x=%zz",
	}
	for name, target := range cases {
		t.Run(name, func(t *testing.T) {
			f := &fakeDiscoverer{}
			rec := do(newDiscoverHandler(f, &testClock{t: t0}), target, "")
			if rec.Code != 400 || errorCode(t, rec) != "invalid_request" {
				t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
			}
			if f.total() != 0 {
				t.Error("upstream called for invalid request")
			}
		})
	}
}

func TestDiscoverAcceptsBoundaries(t *testing.T) {
	for _, target := range []string{
		trendingURL + "?lang=en,es,ca&max=1",
		trendingURL + "?lang=eng&max=50&cat=1234",
		"/v1/podcasts/byguid?guid=" + strings.Repeat("a", 200),
		"/v1/discover/byperson?q=" + strings.Repeat("%C3%B1", 200),
	} {
		rec := do(newDiscoverHandler(&fakeDiscoverer{}, &testClock{t: t0}), target, "")
		if rec.Code != 200 && rec.Code != 404 {
			t.Errorf("%.60s: status = %d", target, rec.Code)
		}
	}
}

func TestDiscoverCachesHitExpiryAndKeys(t *testing.T) {
	cases := []struct {
		name, kind, target, other string
		ttl                       time.Duration
	}{
		{"trending", "trending", trendingURL + "?lang=es,ca&max=5", trendingURL + "?lang=es&max=5", time.Hour},
		{"categories", "categories", categoriesURL, "", 24 * time.Hour},
		{"newshows", "newshows", newShowsURL + "?lang=es,ca&max=5", newShowsURL + "?lang=es&max=5", time.Hour},
		{"byguid", "byguid", byGUIDURL, "/v1/podcasts/byguid?guid=g-2", 24 * time.Hour},
		{"byperson", "byperson", byPersonURL, "/v1/discover/byperson?q=Other", time.Hour},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			f := &fakeDiscoverer{byGUID: &podcastindex.DiscoverPodcast{FeedURL: "https://a/feed", Title: "A"}}
			clock := &testClock{t: t0}
			h := newDiscoverHandler(f, clock)
			do(h, tc.target, "")
			do(h, tc.target, "")
			if f.count(tc.kind) != 1 {
				t.Fatalf("calls after hit = %d, want 1", f.count(tc.kind))
			}
			if tc.name == "trending" { // same key whatever the lang order or case
				do(h, trendingURL+"?lang=CA,es&max=5", "")
				if f.count(tc.kind) != 1 {
					t.Errorf("reordered lang missed the cache")
				}
			}
			if tc.other != "" {
				do(h, tc.other, "")
				if f.count(tc.kind) != 2 {
					t.Errorf("different key hit the cache")
				}
			}
			before := f.count(tc.kind)
			clock.advance(tc.ttl - time.Second)
			do(h, tc.target, "")
			if f.count(tc.kind) != before {
				t.Errorf("expired %v early", tc.ttl)
			}
			clock.advance(time.Second)
			do(h, tc.target, "")
			eventually(t, "refetch after ttl", func() bool { return f.count(tc.kind) == before+1 })
		})
	}
}

func TestByGUIDNotFoundCachedForAnHour(t *testing.T) {
	f := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock)
	do(h, byGUIDURL, "")
	do(h, byGUIDURL, "")
	if f.count("byguid") != 1 {
		t.Fatalf("negative answer not cached: %d calls", f.count("byguid"))
	}
	clock.advance(time.Hour - time.Second)
	do(h, byGUIDURL, "")
	if f.count("byguid") != 1 {
		t.Error("negative answer expired early")
	}
	clock.advance(time.Second)
	f.byGUID = &podcastindex.DiscoverPodcast{FeedURL: "https://a/feed", Title: "A"}
	// The expired negative entry is served while it refreshes in background.
	if rec := do(h, byGUIDURL, ""); rec.Code != 404 {
		t.Errorf("after 1 h: status = %d, want the stale 404", rec.Code)
	}
	eventually(t, "byguid refresh", func() bool { return do(h, byGUIDURL, "").Code == 200 })
	if f.count("byguid") != 2 {
		t.Errorf("calls = %d, want 2", f.count("byguid"))
	}
}

func TestDiscoverServesStaleWhenUpstreamFails(t *testing.T) {
	for _, target := range allDiscoverURLs {
		t.Run(target, func(t *testing.T) {
			f := &fakeDiscoverer{byGUID: &podcastindex.DiscoverPodcast{FeedURL: "https://a/feed", Title: "A"}}
			clock := &testClock{t: t0}
			logger, logs := newSyncLogger()
			h := newDiscoverHandler(f, clock, httpapi.WithLogger(logger))
			fresh := do(h, target, "")
			if fresh.Code != 200 {
				t.Fatalf("fresh status = %d", fresh.Code)
			}
			clock.advance(48 * time.Hour)
			f.setErr(errUpstream429)
			rec := do(h, target, "")
			if rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" {
				t.Fatalf("status = %d X-Cache = %q", rec.Code, rec.Header().Get("X-Cache"))
			}
			if rec.Body.String() != fresh.Body.String() {
				t.Errorf("stale body = %s, want %s", rec.Body, fresh.Body)
			}
			eventually(t, "failed refresh", func() bool { return logs.count("discover upstream failed") == 1 })
			// Upstream recovers: after the backoff the entry refreshes in
			// background, then it is fresh again with no stale mark.
			f.setErr(nil)
			clock.advance(time.Minute)
			if rec := do(h, target, ""); rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" {
				t.Errorf("refreshing: status = %d X-Cache = %q", rec.Code, rec.Header().Get("X-Cache"))
			}
			eventually(t, "fresh again", func() bool {
				rec := do(h, target, "")
				return rec.Code == 200 && rec.Header().Get("X-Cache") == ""
			})
		})
	}
}

func TestDiscover503WhenUpstreamFailsAndNothingCached(t *testing.T) {
	for _, target := range allDiscoverURLs {
		t.Run(target, func(t *testing.T) {
			f := &fakeDiscoverer{err: errUpstream429}
			clock := &testClock{t: t0}
			h := newDiscoverHandler(f, clock)
			rec := do(h, target, "")
			if rec.Code != 503 || errorCode(t, rec) != "discover_upstream_failed" {
				t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
			}
			// Failures are not cached: the next request tries upstream again.
			do(h, target, "")
			if f.total() != 2 {
				t.Errorf("upstream calls = %d, want 2", f.total())
			}
		})
	}
}

func TestDiscoverSingleflightCollapsesConcurrentMisses(t *testing.T) {
	for _, target := range allDiscoverURLs {
		t.Run(target, func(t *testing.T) {
			f := &fakeDiscoverer{gate: make(chan struct{}), byGUID: &podcastindex.DiscoverPodcast{FeedURL: "https://a/feed", Title: "A"}}
			h := newDiscoverHandler(f, &testClock{t: t0}, httpapi.WithRateLimit(1000, time.Minute))
			const n = 8
			codes := make(chan int, n)
			for i := 0; i < n; i++ {
				go func() { codes <- do(h, target, "").Code }()
			}
			deadline := time.Now().Add(5 * time.Second)
			for f.total() == 0 && time.Now().Before(deadline) {
				time.Sleep(time.Millisecond)
			}
			time.Sleep(50 * time.Millisecond) // let the others join the flight
			close(f.gate)
			for i := 0; i < n; i++ {
				if c := <-codes; c != 200 {
					t.Errorf("status = %d", c)
				}
			}
			if f.total() != 1 {
				t.Errorf("upstream calls = %d, want 1", f.total())
			}
		})
	}
}

func TestDiscoverRateLimitSharedAndPerIP(t *testing.T) {
	f := &fakeDiscoverer{}
	h := newDiscoverHandler(f, &testClock{t: t0}, httpapi.WithRateLimit(2, time.Minute))
	if do(h, trendingURL, "1.2.3.4:1").Code != 200 || do(h, categoriesURL, "1.2.3.4:1").Code != 200 {
		t.Fatal("first two requests must pass")
	}
	rec := do(h, byGUIDURL, "1.2.3.4:1")
	if rec.Code != 429 || errorCode(t, rec) != "rate_limited" || rec.Header().Get("Retry-After") == "" {
		t.Fatalf("status = %d retry = %q", rec.Code, rec.Header().Get("Retry-After"))
	}
	if do(h, byPersonURL, "1.2.3.4:1").Code != 429 {
		t.Error("limit not shared across discover endpoints")
	}
	if do(h, trendingURL, "5.6.7.8:1").Code != 200 {
		t.Error("another IP must have its own budget")
	}
}

func TestDiscoverRateLimitIndependentFromSearch(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithDiscoverer(&fakeDiscoverer{}), httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithRateLimit(1, time.Minute))
	if do(h, "/v1/search/podcasts?q=x", "1.2.3.4:1").Code != 200 {
		t.Fatal("search")
	}
	if do(h, trendingURL, "1.2.3.4:1").Code != 200 {
		t.Error("search must not consume the discover budget")
	}
}

func TestDiscoverUnavailableWithoutCredentials(t *testing.T) {
	h := httpapi.NewHandler()
	for _, target := range allDiscoverURLs {
		rec := do(h, target, "")
		if rec.Code != 503 || errorCode(t, rec) != "discover_unavailable" {
			t.Errorf("%s: status = %d body = %s", target, rec.Code, rec.Body)
		}
	}
	if do(h, "/health", "").Code != 200 {
		t.Error("/health must still serve")
	}
}

func TestDiscoverRequiresAppToken(t *testing.T) {
	f := &fakeDiscoverer{}
	h := newDiscoverHandler(f, &testClock{t: t0}, httpapi.WithAppToken(testToken))
	for _, target := range allDiscoverURLs {
		if rec := do(h, target, ""); rec.Code != 401 {
			t.Errorf("%s without token: status = %d", target, rec.Code)
		}
		req := httptest.NewRequest(http.MethodGet, target, nil)
		req.Header.Set("X-App-Token", testToken)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code == 401 {
			t.Errorf("%s with token: status = 401", target)
		}
	}
}

func TestDiscoverNeverLogsQueryOrForwardsIdentity(t *testing.T) {
	logger, buf := newSyncLogger()
	f := &fakeDiscoverer{err: errUpstream429}
	h := newDiscoverHandler(f, &testClock{t: t0}, httpapi.WithLogger(logger))
	do(h, "/v1/discover/byperson?q=SecretName", "9.9.9.9:1")
	do(h, "/v1/podcasts/byguid?guid=secret-guid", "9.9.9.9:1")
	do(h, trendingURL+"?lang=es&cat=77", "9.9.9.9:1")
	// The record's own time= attribute can hold any digits ("14:53:47.677Z"
	// once matched "77"), so it is left out of the search.
	logged := regexp.MustCompile(`time=\S+`).ReplaceAllString(buf.String(), "")
	for _, s := range []string{"SecretName", "secret-guid", "9.9.9.9", "77"} {
		if strings.Contains(logged, s) {
			t.Errorf("log contains %q: %s", s, buf.String())
		}
	}
	if buf.String() == "" {
		t.Error("upstream failure should be logged (fixed text)")
	}
}

func TestDiscoverServesExpiredEntryAtOnceAndRefreshesOncePerKey(t *testing.T) {
	f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{{FeedURL: "https://old/feed", Title: "Old"}}}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock, httpapi.WithRateLimit(1000, time.Minute))
	do(h, trendingURL, "")
	clock.advance(2 * time.Hour)
	f.mu.Lock()
	f.trending = []podcastindex.DiscoverPodcast{{FeedURL: "https://new/feed", Title: "New"}}
	f.mu.Unlock()
	gate := make(chan struct{})
	f.setGate(gate)
	for i := 0; i < 3; i++ { // upstream is stuck: every caller still answers at once
		rec := do(h, trendingURL, "")
		if rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" || !strings.Contains(rec.Body.String(), "Old") {
			t.Fatalf("request %d: status = %d X-Cache = %q body = %s", i, rec.Code, rec.Header().Get("X-Cache"), rec.Body)
		}
	}
	eventually(t, "background refresh to start", func() bool { return f.count("trending") == 2 })
	if f.count("trending") != 2 {
		t.Errorf("upstream calls = %d, want 1 initial + 1 background", f.count("trending"))
	}
	close(gate)
	eventually(t, "fresh answer", func() bool {
		rec := do(h, trendingURL, "")
		return rec.Header().Get("X-Cache") == "" && strings.Contains(rec.Body.String(), "New")
	})
	if f.count("trending") != 2 {
		t.Errorf("upstream calls = %d, want 2", f.count("trending"))
	}
}

func TestDiscoverBacksOffAfterFailedRefresh(t *testing.T) {
	f := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	logger, logs := newSyncLogger()
	h := newDiscoverHandler(f, clock, httpapi.WithLogger(logger), httpapi.WithRateLimit(1000, time.Minute))
	do(h, categoriesURL, "")
	clock.advance(25 * time.Hour)
	f.setErr(errUpstream429)
	do(h, categoriesURL, "")
	eventually(t, "failed refresh", func() bool { return logs.count("discover upstream failed") == 1 })
	if f.count("categories") != 2 {
		t.Fatalf("calls = %d, want 2", f.count("categories"))
	}
	clock.advance(59 * time.Second)
	if rec := do(h, categoriesURL, ""); rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" {
		t.Fatalf("in backoff: status = %d X-Cache = %q", rec.Code, rec.Header().Get("X-Cache"))
	}
	time.Sleep(20 * time.Millisecond)
	if f.count("categories") != 2 {
		t.Errorf("refetched %d times inside the 60 s backoff", f.count("categories"))
	}
	clock.advance(time.Second)
	do(h, categoriesURL, "")
	eventually(t, "refetch after backoff", func() bool { return f.count("categories") == 3 })
}

func TestDiscoverLogsEachFailedFetchOnceWithOnlyTheCategory(t *testing.T) {
	// Stale answer: the failure is still logged.
	f := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	logger, logs := newSyncLogger()
	h := newDiscoverHandler(f, clock, httpapi.WithLogger(logger))
	do(h, "/v1/discover/byperson?q=SecretName", "")
	clock.advance(2 * time.Hour)
	f.setErr(errUpstream429)
	if rec := do(h, "/v1/discover/byperson?q=SecretName", ""); rec.Header().Get("X-Cache") != "stale" {
		t.Fatalf("not stale: %d", rec.Code)
	}
	eventually(t, "log line", func() bool { return logs.count("discover upstream failed") == 1 })
	if !strings.Contains(logs.String(), "reason=other") || !strings.Contains(logs.String(), "endpoint=byperson") || strings.Contains(logs.String(), "SecretName") {
		t.Errorf("log = %s", logs)
	}

	// Many callers share one failed fetch: one line, not one per waiter.
	f2 := &fakeDiscoverer{gate: make(chan struct{}), err: errUpstream429}
	logger2, logs2 := newSyncLogger()
	h2 := newDiscoverHandler(f2, &testClock{t: t0}, httpapi.WithLogger(logger2), httpapi.WithRateLimit(1000, time.Minute))
	const n = 6
	codes := make(chan int, n)
	for i := 0; i < n; i++ {
		go func() { codes <- do(h2, trendingURL, "").Code }()
	}
	eventually(t, "fetch start", func() bool { return f2.total() == 1 })
	time.Sleep(50 * time.Millisecond)
	close(f2.gate)
	for i := 0; i < n; i++ {
		if c := <-codes; c != 503 {
			t.Errorf("status = %d", c)
		}
	}
	if got := logs2.count("discover upstream failed"); got != 1 {
		t.Errorf("failure lines = %d, want 1: %s", got, logs2)
	}
}

func TestDiscoverFailureLogsAreCapped(t *testing.T) {
	f := &fakeDiscoverer{err: errUpstream429}
	clock := &testClock{t: t0}
	logger, logs := newSyncLogger()
	h := newDiscoverHandler(f, clock, httpapi.WithLogger(logger), httpapi.WithRateLimit(1000, time.Minute))
	fail := func(n int) {
		for i := 0; i < n; i++ {
			do(h, "/v1/podcasts/byguid?guid=g-"+strconv.Itoa(int(clock.now().Unix()))+"-"+strconv.Itoa(i), "")
		}
	}
	fail(40)
	if got := logs.count("discover upstream failed"); got != 10 {
		t.Errorf("failure lines = %d, want 10", got)
	}
	if got := logs.count("discover failures suppressed"); got != 1 {
		t.Errorf("suppression lines = %d, want 1: %s", got, logs)
	}
	clock.advance(time.Minute)
	fail(1)
	if got := logs.count("discover upstream failed"); got != 11 {
		t.Errorf("failure lines after the window = %d, want 11", got)
	}
}

func TestDiscoverBoundsConcurrentUpstreamFetches(t *testing.T) {
	f := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock, httpapi.WithRateLimit(1000, time.Minute))
	do(h, "/v1/discover/byperson?q=warm", "")
	clock.advance(2 * time.Hour)
	f.setGate(make(chan struct{}))
	gate := f.gate

	const limit = 6 // byperson's share of the 8 slots
	codes := make(chan int, limit)
	for i := 0; i < limit; i++ {
		q := "/v1/discover/byperson?q=key" + strconv.Itoa(i)
		go func() { codes <- do(h, q, "").Code }()
	}
	eventually(t, "slots to fill", func() bool { return f.count("byperson") == 1+limit })

	// One more distinct key: no slot, fails at once without calling upstream.
	if rec := do(h, "/v1/discover/byperson?q=extra", ""); rec.Code != 503 || errorCode(t, rec) != "discover_upstream_failed" {
		t.Errorf("extra key: status = %d body = %s", rec.Code, rec.Body)
	}
	// A key with an expired entry gets it, stale.
	if rec := do(h, "/v1/discover/byperson?q=warm", ""); rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" {
		t.Errorf("warm key: status = %d X-Cache = %q", rec.Code, rec.Header().Get("X-Cache"))
	}
	if f.count("byperson") != 1+limit {
		t.Errorf("upstream calls = %d, want %d", f.count("byperson"), 1+limit)
	}
	close(gate)
	for i := 0; i < limit; i++ {
		if c := <-codes; c != 200 {
			t.Errorf("status = %d", c)
		}
	}
	// Slots are released: a new key goes through.
	if rec := do(h, "/v1/discover/byperson?q=extra", ""); rec.Code != 200 {
		t.Errorf("after release: status = %d", rec.Code)
	}
}

// fillSlots starts n gated byperson fetches (distinct keys) and waits until all
// are in flight. The returned channel yields their status codes.
func fillSlots(t *testing.T, h http.Handler, f *fakeDiscoverer, n int) chan int {
	t.Helper()
	f.setGate(make(chan struct{}))
	codes := make(chan int, n+2)
	for i := 0; i < n; i++ {
		q := "/v1/discover/byperson?q=fill" + strconv.Itoa(i)
		go func() { codes <- do(h, q, "").Code }()
	}
	eventually(t, "slots to fill", func() bool { return f.count("byperson") == n })
	return codes
}

func TestDiscoverBusyIsLoggedOncePerMinuteAndKeepsCauseCap(t *testing.T) {
	f := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	logger, logs := newSyncLogger()
	h := newDiscoverHandler(f, clock, httpapi.WithLogger(logger), httpapi.WithRateLimit(1000, time.Minute))
	codes := fillSlots(t, h, f, 6)
	busy := func(n int) {
		for i := 0; i < n; i++ {
			if rec := do(h, "/v1/discover/byperson?q=over"+strconv.Itoa(i), ""); rec.Code != 503 {
				t.Fatalf("busy status = %d", rec.Code)
			}
		}
	}
	busy(30)
	if got := logs.count("reason=busy"); got != 1 {
		t.Errorf("busy lines = %d, want 1: %s", got, logs)
	}
	if got := logs.count("discover failures suppressed"); got != 0 {
		t.Errorf("busy fed the cause cap: %s", logs)
	}
	clock.advance(time.Minute)
	busy(5)
	if got := logs.count("reason=busy"); got != 2 {
		t.Errorf("busy lines after the window = %d, want 2", got)
	}
	close(f.gate)
	for i := 0; i < 6; i++ {
		<-codes
	}

	// Busy lines do not use up the cause cap: 10 cause lines still come out.
	f.setGate(nil)
	f.setErr(errUpstream429)
	for i := 0; i < 12; i++ {
		do(h, "/v1/podcasts/byguid?guid=c-"+strconv.Itoa(i), "")
	}
	if got := logs.count("reason=other"); got != 10 {
		t.Errorf("cause lines = %d, want 10: %s", got, logs)
	}
}

func TestDiscoverReservesSlotsForTrendingAndCategories(t *testing.T) {
	f := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock, httpapi.WithRateLimit(1000, time.Minute))
	codes := fillSlots(t, h, f, 6) // byperson at its cap of 6 of 8

	// byperson and byguid are both refused now, without calling upstream.
	for _, u := range []string{"/v1/discover/byperson?q=extra", "/v1/podcasts/byguid?guid=extra"} {
		if rec := do(h, u, ""); rec.Code != 503 {
			t.Errorf("%s: status = %d, want 503", u, rec.Code)
		}
	}
	if f.count("byguid") != 0 || f.count("byperson") != 6 {
		t.Errorf("upstream calls: byperson=%d byguid=%d", f.count("byperson"), f.count("byguid"))
	}
	// trending and categories still get the 2 reserved slots.
	go func() { codes <- do(h, trendingURL, "").Code }()
	go func() { codes <- do(h, categoriesURL, "").Code }()
	eventually(t, "reserved fetches", func() bool { return f.count("trending") == 1 && f.count("categories") == 1 })
	// All 8 in use: a different trending key has no slot.
	if rec := do(h, trendingURL+"?max=5", ""); rec.Code != 503 {
		t.Errorf("ninth fetch: status = %d, want 503", rec.Code)
	}
	close(f.gate)
	for i := 0; i < 8; i++ {
		if c := <-codes; c != 200 {
			t.Errorf("status = %d", c)
		}
	}
	// Caps are released: byperson goes through again.
	if rec := do(h, "/v1/discover/byperson?q=extra", ""); rec.Code != 200 {
		t.Errorf("after release: status = %d", rec.Code)
	}
}

// An empty trending answer is cached only briefly: a provider glitch must not
// leave the shelf empty for the whole hour.
func TestTrendingEmptyAnswerIsCachedBriefly(t *testing.T) {
	f := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock, httpapi.WithRateLimit(1000, time.Minute))
	rec := do(h, trendingURL, "")
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != `{"podcasts":[]}` {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
	clock.advance(4 * time.Minute)
	do(h, trendingURL, "")
	if f.count("trending") != 1 {
		t.Fatalf("upstream calls = %d after 4 min, want the empty answer still cached", f.count("trending"))
	}
	f.mu.Lock()
	f.trending = []podcastindex.DiscoverPodcast{{FeedURL: "https://new/feed", Title: "New"}}
	f.mu.Unlock()
	clock.advance(2 * time.Minute) // 6 min: far short of the hour
	do(h, trendingURL, "")
	eventually(t, "refresh of the empty answer", func() bool {
		rec := do(h, trendingURL, "")
		return rec.Header().Get("X-Cache") == "" && strings.Contains(rec.Body.String(), "New")
	})
	if f.count("trending") != 2 {
		t.Errorf("upstream calls = %d, want 2", f.count("trending"))
	}
}

// A non-empty answer keeps its hour.
func TestTrendingNonEmptyAnswerIsCachedAnHour(t *testing.T) {
	f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{{FeedURL: "https://a/feed", Title: "A"}}}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock, httpapi.WithRateLimit(1000, time.Minute))
	do(h, trendingURL, "")
	clock.advance(59 * time.Minute)
	rec := do(h, trendingURL, "")
	if f.count("trending") != 1 || rec.Header().Get("X-Cache") != "" {
		t.Errorf("calls = %d, X-Cache = %q", f.count("trending"), rec.Header().Get("X-Cache"))
	}
}

// An empty categories answer is cached only briefly, like trending: a provider
// glitch must not leave the chips out for a day.
func TestCategoriesEmptyAnswerIsCachedBriefly(t *testing.T) {
	f := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock, httpapi.WithRateLimit(1000, time.Minute))
	rec := do(h, categoriesURL, "")
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != `{"categories":[]}` {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
	clock.advance(4 * time.Minute)
	do(h, categoriesURL, "")
	if f.count("categories") != 1 {
		t.Fatalf("upstream calls = %d after 4 min, want the empty answer still cached", f.count("categories"))
	}
	f.mu.Lock()
	f.cats = []podcastindex.Category{{ID: 1, Name: "Arts"}}
	f.mu.Unlock()
	clock.advance(2 * time.Minute) // 6 min: far short of the day
	do(h, categoriesURL, "")
	eventually(t, "refresh of the empty answer", func() bool {
		rec := do(h, categoriesURL, "")
		return rec.Header().Get("X-Cache") == "" && strings.Contains(rec.Body.String(), "Arts")
	})
	if f.count("categories") != 2 {
		t.Errorf("upstream calls = %d, want 2", f.count("categories"))
	}
}

// A non-empty answer keeps its day.
func TestCategoriesNonEmptyAnswerIsCachedADay(t *testing.T) {
	f := &fakeDiscoverer{cats: []podcastindex.Category{{ID: 1, Name: "Arts"}}}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock, httpapi.WithRateLimit(1000, time.Minute))
	do(h, categoriesURL, "")
	clock.advance(23 * time.Hour)
	rec := do(h, categoriesURL, "")
	if f.count("categories") != 1 || rec.Header().Get("X-Cache") != "" {
		t.Errorf("calls = %d, X-Cache = %q", f.count("categories"), rec.Header().Get("X-Cache"))
	}
}
