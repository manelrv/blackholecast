package httpapi_test

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/podcastindex"
)

const homePath = "/v1/discover/home"

// curatedFile is the embedded curated list as source of the URLs.
func curatedFile(t *testing.T) map[string][]string {
	t.Helper()
	raw, err := os.ReadFile("curated_home.json")
	if err != nil {
		t.Fatal(err)
	}
	var m map[string][]string
	if err := json.Unmarshal(raw, &m); err != nil {
		t.Fatal(err)
	}
	return m
}

// knownCurated makes Podcast Index know every curated feed of lang, titled
// "<lang>-<position>".
func knownCurated(t *testing.T, f *fakeDiscoverer, lang string) []string {
	t.Helper()
	urls := curatedFile(t)[lang]
	f.byFeedURL = map[string]*podcastindex.DiscoverPodcast{}
	for i, u := range urls {
		f.byFeedURL[u] = &podcastindex.DiscoverPodcast{FeedURL: u, Title: fmt.Sprintf("%s-%d", lang, i), Categories: []podcastindex.Category{}}
	}
	return urls
}

func trendingEntry(n int) podcastindex.DiscoverPodcast {
	return podcastindex.DiscoverPodcast{FeedURL: fmt.Sprintf("https://t%d/feed", n), Title: fmt.Sprintf("T%d", n), Categories: []podcastindex.Category{}}
}

func homeTitles(t *testing.T, target string, f *fakeDiscoverer) string {
	t.Helper()
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), target, "")
	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	return bodyTitles(t, rec.Body.Bytes())
}

func bodyTitles(t *testing.T, body []byte) string {
	t.Helper()
	var got struct {
		Podcasts []struct{ Title string }
	}
	if err := json.Unmarshal(body, &got); err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, p := range got.Podcasts {
		out = append(out, p.Title)
	}
	return strings.Join(out, ",")
}

func TestCuratedFileHasTheApprovedLists(t *testing.T) {
	m := curatedFile(t)
	first := map[string][]string{
		"en": {"https://feeds.simplecast.com/Sl5CSM3S", "https://feeds.simplecast.com/EmVW7VGp"},
		"es": {
			"https://www.ivoox.com/feed_fg_f167643_filtro_1.xml", "https://feeds.ivoox.com/feed_fg_f1320674_filtro_1.xml",
			"https://feeds.ivoox.com/feed_fg_f1584763_filtro_1.xml", "https://feeds.ivoox.com/feed_fg_f11277629_filtro_1.xml",
		},
		"ca": {"https://dinamics.3cat.cat/public/podcast/catradio/xml/9/5/podprograma1859.xml", "https://anchor.fm/s/10e30d900/podcast/rss"},
	}
	size := map[string]int{"en": 8, "es": 11, "ca": 8}
	for lang, want := range first {
		urls := m[lang]
		if len(urls) != size[lang] {
			t.Errorf("%s: %d feeds, want %d", lang, len(urls), size[lang])
		}
		for i, u := range want {
			if urls[i] != u {
				t.Errorf("%s[%d] = %q, want %q", lang, i, urls[i], u)
			}
		}
		seen := map[string]bool{}
		for _, u := range urls {
			if !strings.HasPrefix(u, "https://") || seen[u] {
				t.Errorf("%s: bad or repeated feed URL %q", lang, u)
			}
			seen[u] = true
		}
	}
	if len(m) != 3 {
		t.Errorf("languages = %d, want en, es, ca only", len(m))
	}
}

// Four curated shows were skipped silently because Podcast Index does not
// index the URL the file listed (podcastindex_feeds.db of 2026-12-13):
//   - Entiende Tu Mente is indexed (feed id 2074762) under the ivoox mirror of
//     the publisher's feed (same 466 episodes as the Acast feed), so the file
//     lists that URL;
//   - Popap (feed id 8161678) and La Sotana (feed id 8161679) are indexed under
//     their current https feeds since they were submitted on 2026-12-17;
//   - La Escóbula de la Brújula stays out: Podcast Index maps the official
//     Podium feed to an old http feed of 2022 ("already exists" on submit), and
//     the indexed Spreaker copy is another publisher's.
func TestCuratedFileListsOnlyFeedsPodcastIndexResolves(t *testing.T) {
	m := curatedFile(t)
	has := func(lang, u string) bool {
		for _, x := range m[lang] {
			if x == u {
				return true
			}
		}
		return false
	}
	if !has("es", "https://ar.ivoox.com/es/espodcast-entiende-tu-mente_fg_f1394032_filtro_1.xml") {
		t.Error("es: Entiende Tu Mente must use the URL Podcast Index indexed")
	}
	for _, u := range []string{
		"https://anchor.fm/s/10e30d900/podcast/rss",
		"https://dinamics.3cat.cat/public/podcast/catradio/xml/7/3/podprograma1737.xml",
	} {
		if !has("ca", u) {
			t.Errorf("ca: %s is indexed and must be listed", u)
		}
	}
	for lang, gone := range map[string][]string{
		"es": {
			"https://feeds.acast.com/public/shows/69779e4cf4b515342e3b249c",
			"https://www.omnycontent.com/d/playlist/2446592a-b80e-4d28-a4fd-ae4c0140ac11/9afe58f0-d402-4e05-a5ce-aead00a0ba96/fd25a142-cbf1-4f2b-9146-aead00a0bab7/podcast.rss",
		},
	} {
		for _, u := range gone {
			if has(lang, u) {
				t.Errorf("%s: %s is not indexed by Podcast Index and must stay out", lang, u)
			}
		}
	}
}

// Podcast Index's byfeedurl is an exact match on the URL it indexed, which is
// not always the one the publisher serves today. These two curated shows are
// indexed (podcastindex_feeds.db of 2026-12-05) under:
//   - Hard Fork (feed id 1026613): https://feeds.simplecast.com/l2i9YnTd, not
//     the Apple Podcasts feed https://feeds.simplecast.com/6HKOhNgS;
//   - El hijo del aprendiz de Satanás (feed id 3242820): www.ivoox.com, not
//     feeds.ivoox.com as its siblings.
func TestHomeCuratedFeedsUseTheURLPodcastIndexIndexed(t *testing.T) {
	known := map[string]string{
		"en": "https://feeds.simplecast.com/l2i9YnTd",
		"es": "https://www.ivoox.com/feed_fg_f167643_filtro_1.xml",
	}
	titles := map[string]string{"en": "Hard Fork", "es": "El hijo del aprendiz de Satanás"}
	for lang, u := range known {
		f := &fakeDiscoverer{byFeedURL: map[string]*podcastindex.DiscoverPodcast{
			u: {FeedURL: u, Title: titles[lang], Categories: []podcastindex.Category{}},
		}}
		if got := homeTitles(t, homePath+"?lang="+lang+"&max=20", f); got != titles[lang] {
			t.Errorf("%s: titles = %q, want %q (the curated file must list %s)", lang, got, titles[lang], u)
		}
	}
}

func TestHomeCuratedFirstInFileOrderThenTrending(t *testing.T) {
	f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{trendingEntry(1), trendingEntry(2)}}
	knownCurated(t, f, "ca")
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), homePath+"?lang=ca&max=20", "")
	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	if got := bodyTitles(t, rec.Body.Bytes()); got != "ca-0,ca-1,ca-2,ca-3,ca-4,ca-5,ca-6,ca-7,T1,T2" {
		t.Errorf("titles = %s", got)
	}
	if strings.Join(f.langs, ",") != "ca" || f.cat != "" {
		t.Errorf("trending args = %v %q, want the same language and no category", f.langs, f.cat)
	}
	if rec.Header().Get("X-Cache") != "" {
		t.Error("fresh answer marked stale")
	}
}

func TestHomeResponseShapeIsTrendingResponse(t *testing.T) {
	f := &fakeDiscoverer{byFeedURL: map[string]*podcastindex.DiscoverPodcast{
		curatedFile(t)["en"][0]: {FeedURL: curatedFile(t)["en"][0], Title: "A", Author: ptr("Au"), Categories: []podcastindex.Category{{ID: 62, Name: "History"}}, PodcastGUID: ptr("g-1")},
	}}
	rec := do(newDiscoverHandler(f, &testClock{t: t0}), homePath+"?lang=EN&max=1", "")
	want := `{"podcasts":[{"feedUrl":"https://feeds.simplecast.com/Sl5CSM3S","title":"A","author":"Au","artwork":null,"language":null,"categories":[{"id":62,"name":"History"}],"podcastGuid":"g-1","trendScore":null}]}`
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != want {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
}

func TestHomeSkipsUnknownAndFailedCuratedFeeds(t *testing.T) {
	f := &fakeDiscoverer{}
	urls := knownCurated(t, f, "en")
	delete(f.byFeedURL, urls[0])                               // unknown to Podcast Index
	f.byFeedURLErr = map[string]error{urls[2]: errUpstream429} // fails
	if got := homeTitles(t, homePath+"?lang=en&max=3", f); got != "en-1,en-3,en-4" {
		t.Errorf("titles = %s, want the known ones in file order", got)
	}
}

func TestHomeDedupsByFeedURLKeepingTheCuratedPosition(t *testing.T) {
	f := &fakeDiscoverer{}
	urls := knownCurated(t, f, "en")
	dup := trendingEntry(9)
	dup.FeedURL = urls[1]
	f.trending = []podcastindex.DiscoverPodcast{dup, trendingEntry(1), trendingEntry(1)}
	if got := homeTitles(t, homePath+"?lang=en&max=20", f); got != "en-0,en-1,en-2,en-3,en-4,en-5,en-6,en-7,T1" {
		t.Errorf("titles = %s", got)
	}
}

func TestHomeTrimsToMaxWithoutAskingTrendingWhenCuratedFillsIt(t *testing.T) {
	f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{trendingEntry(1)}}
	knownCurated(t, f, "es")
	if got := homeTitles(t, homePath+"?lang=es&max=3", f); got != "es-0,es-1,es-2" {
		t.Errorf("titles = %s", got)
	}
	if f.count("trending") != 0 {
		t.Error("trending asked although curated fills max")
	}
}

func TestHomeTrimsTrendingToMax(t *testing.T) {
	f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{trendingEntry(1), trendingEntry(2), trendingEntry(3), trendingEntry(4)}}
	knownCurated(t, f, "en")
	if got := homeTitles(t, homePath+"?lang=en&max=10", f); got != "en-0,en-1,en-2,en-3,en-4,en-5,en-6,en-7,T1,T2" {
		t.Errorf("titles = %s", got)
	}
}

func TestHomeLanguageWithoutCuratedListGetsOnlyTrending(t *testing.T) {
	for _, lang := range []string{"?lang=fr", "?lang=", "", "?max=8"} {
		f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{trendingEntry(1), trendingEntry(2)}}
		if got := homeTitles(t, homePath+lang, f); got != "T1,T2" {
			t.Errorf("%q: titles = %s", lang, got)
		}
		if f.count("byfeedurl") != 0 {
			t.Errorf("%q: curated lookups for a language without a list", lang)
		}
		if lang == "?lang=fr" && strings.Join(f.langs, ",") != "fr" {
			t.Errorf("trending langs = %v", f.langs)
		}
		if lang != "?lang=fr" && len(f.langs) != 0 {
			t.Errorf("%q: trending langs = %v, want any language", lang, f.langs)
		}
	}
}

func TestHomeDefaultMaxIsEight(t *testing.T) {
	f := &fakeDiscoverer{}
	for i := 1; i <= 12; i++ {
		f.trending = append(f.trending, trendingEntry(i))
	}
	if got := homeTitles(t, homePath+"?lang=fr", f); got != "T1,T2,T3,T4,T5,T6,T7,T8" {
		t.Errorf("titles = %s", got)
	}
	if f.max != 8 {
		t.Errorf("trending max = %d, want 8", f.max)
	}
}

func TestHomeStillAnswersWhenEveryCuratedLookupFails(t *testing.T) {
	f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{trendingEntry(1)}}
	knownCurated(t, f, "en")
	f.byFeedURLErr = map[string]error{}
	for _, u := range curatedFile(t)["en"] {
		f.byFeedURLErr[u] = errUpstream429
	}
	if got := homeTitles(t, homePath+"?lang=en", f); got != "T1" {
		t.Errorf("titles = %s", got)
	}
}

func TestHomeFailsWhenTrendingFailsSoStaleApplies(t *testing.T) {
	f := &fakeDiscoverer{}
	knownCurated(t, f, "en")
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock)
	target := homePath + "?lang=en&max=20"
	fresh := do(h, target, "")
	if fresh.Code != 200 {
		t.Fatalf("status = %d", fresh.Code)
	}
	clock.advance(2 * time.Hour)
	f.setErr(errUpstream429)
	rec := do(h, target, "")
	if rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" || rec.Body.String() != fresh.Body.String() {
		t.Fatalf("status = %d X-Cache = %q body = %s", rec.Code, rec.Header().Get("X-Cache"), rec.Body)
	}
}

func TestHomeCaching(t *testing.T) {
	f := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{trendingEntry(1)}}
	knownCurated(t, f, "en")
	clock := &testClock{t: t0}
	h := newDiscoverHandler(f, clock)
	do(h, homePath+"?lang=en&max=10", "")
	do(h, homePath+"?lang=EN&max=10", "")
	if f.count("trending") != 1 || f.count("byfeedurl") != 8 {
		t.Fatalf("calls: trending %d, byfeedurl %d, want 1 and 8", f.count("trending"), f.count("byfeedurl"))
	}
	// Another max is another key, but the curated lookups are shared (24 h).
	do(h, homePath+"?lang=en&max=9", "")
	if f.count("trending") != 2 || f.count("byfeedurl") != 8 {
		t.Errorf("calls: trending %d, byfeedurl %d, want 2 and 8", f.count("trending"), f.count("byfeedurl"))
	}
	clock.advance(time.Hour - time.Second)
	do(h, homePath+"?lang=en&max=10", "")
	if f.count("trending") != 2 {
		t.Error("answer expired before 1 h")
	}
	clock.advance(time.Second)
	if rec := do(h, homePath+"?lang=en&max=10", ""); rec.Header().Get("X-Cache") != "stale" {
		t.Error("expired answer not served stale while it refreshes")
	}
	eventually(t, "home refresh", func() bool { return f.count("trending") == 3 })
	if f.count("byfeedurl") != 8 {
		t.Errorf("byfeedurl calls = %d, want the 24 h lookups kept", f.count("byfeedurl"))
	}
}

func TestHomeValidation(t *testing.T) {
	for name, target := range map[string]string{
		"lang region":     homePath + "?lang=en-US",
		"lang one letter": homePath + "?lang=e",
		"lang 4 letters":  homePath + "?lang=engl",
		"lang two values": homePath + "?lang=en,es",
		"lang digits":     homePath + "?lang=e1",
		"lang repeated":   homePath + "?lang=en&lang=es",
		"max zero":        homePath + "?max=0",
		"max 21":          homePath + "?max=21",
		"max text":        homePath + "?max=abc",
		"max empty":       homePath + "?max=",
		"max repeated":    homePath + "?max=1&max=2",
		"bad escape":      homePath + "?lang=%zz",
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
	// The bounds themselves are valid.
	for _, target := range []string{homePath + "?max=1", homePath + "?max=20", homePath + "?lang=ES"} {
		if rec := do(newDiscoverHandler(&fakeDiscoverer{}, &testClock{t: t0}), target, ""); rec.Code != 200 {
			t.Errorf("%s: status = %d", target, rec.Code)
		}
	}
}
