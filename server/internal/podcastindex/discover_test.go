package podcastindex_test

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"testing"

	"blackholecast/server/internal/podcastindex"
)

func capture(body string, status int) (http.Handler, *url.URL, *http.Header) {
	var u url.URL
	var h http.Header
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		u = *r.URL
		h = r.Header.Clone()
		w.WriteHeader(status)
		_, _ = w.Write([]byte(body))
	}), &u, &h
}

// trendingRig answers /podcasts/trending with trending, recording the query.
type trendingRig struct {
	trending      string
	trendingQuery url.Values
	otherPaths    []string
}

func (r *trendingRig) client(t *testing.T, opts ...podcastindex.Option) *podcastindex.Client {
	return newClient(t, http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.URL.Path != "/podcasts/trending" {
			r.otherPaths = append(r.otherPaths, req.URL.Path)
			http.NotFound(w, req)
			return
		}
		r.trendingQuery = req.URL.Query()
		_, _ = w.Write([]byte(r.trending))
	}), opts...)
}

// feedJSON is a trending entry shaped like Podcast Index's documented
// feed_trending object (no podcastGuid, no episodeCount); age is seconds
// before fixedNow.
func feedJSON(n int, age int64) string {
	return fmt.Sprintf(`{"id":%d,"url":"https://f%d/feed","title":"F%d","newestItemPublishTime":%d}`,
		n, n, n, fixedNow.Unix()-age)
}

func titles(ps []podcastindex.DiscoverPodcast) string {
	var out []string
	for _, p := range ps {
		out = append(out, p.Title)
	}
	return strings.Join(out, ",")
}

const thirtyDays = 30 * 24 * 60 * 60

func TestTrendingMapsParamsAndFeeds(t *testing.T) {
	newest := fixedNow.Unix() - 3600
	rig := &trendingRig{
		trending: fmt.Sprintf(`{"status":"true","feeds":[
	 {"url":"https://a/feed","title":"A","author":"Au","image":"https://i","artwork":"https://art","language":"es","categories":{"62":"History","10":"Arts"},"trendScore":58,"newestItemPublishTime":%[1]d},
	 {"url":"https://music/feed","title":"M","medium":"music","newestItemPublishTime":%[1]d},
	 {"url":"ftp://c/feed","title":"C","newestItemPublishTime":%[1]d},
	 {"url":"https://a/feed","title":"dup","newestItemPublishTime":%[1]d}]}`, newest),
	}
	c := rig.client(t)

	got, err := c.Trending(context.Background(), []string{"es", "ca"}, "62", 7)
	if err != nil {
		t.Fatal(err)
	}
	q := rig.trendingQuery
	if q.Get("lang") != "es,ca" || q.Get("cat") != "62" {
		t.Errorf("query = %v", q)
	}
	s := func(v string) *string { return &v }
	f := func(v float64) *float64 { return &v }
	want := []podcastindex.DiscoverPodcast{
		{FeedURL: "https://a/feed", Title: "A", Author: s("Au"), Artwork: s("https://art"), Language: s("es"),
			Categories: []podcastindex.Category{{ID: 10, Name: "Arts"}, {ID: 62, Name: "History"}}, TrendScore: f(58)},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got  %+v\nwant %+v", got, want)
	}
}

// Regression: production answered an empty Trending because every entry of
// the real feed_trending object (no podcastGuid) was dropped.
func TestTrendingKeepsFreshEntriesOfTheRealFeedShape(t *testing.T) {
	rig := &trendingRig{trending: fmt.Sprintf(`{"status":"true","feeds":[
	 {"id":1,"url":"https://a/feed","title":"A","description":"d","author":"Au","image":"https://i","artwork":"https://art","newestItemPublishTime":%[1]d,"itunesId":5,"trendScore":9,"language":"en","categories":{"1":"Arts"}},
	 {"id":2,"url":"https://b/feed","title":"B","description":"d","author":"Au","image":"https://i","artwork":"https://art","newestItemPublishTime":%[1]d,"itunesId":6,"trendScore":8,"language":"en","categories":{"2":"Books"}}]}`, fixedNow.Unix()-60)}
	got, err := rig.client(t).Trending(context.Background(), []string{"en"}, "", 10)
	if err != nil {
		t.Fatal(err)
	}
	if titles(got) != "A,B" {
		t.Errorf("kept %q, want A,B", titles(got))
	}
	if len(rig.otherPaths) != 0 {
		t.Errorf("unexpected upstream calls: %v", rig.otherPaths)
	}
}

func TestTrendingSendsNotCatAndOverfetches(t *testing.T) {
	rig := &trendingRig{trending: `{"status":"true","feeds":[]}`}
	if _, err := rig.client(t).Trending(context.Background(), nil, "", 8); err != nil {
		t.Fatal(err)
	}
	// Religion & Spirituality 60-66, Kids & Family 36-41 (categories.json).
	if got := rig.trendingQuery.Get("notcat"); got != "36,37,38,39,40,41,60,61,62,63,64,65,66" {
		t.Errorf("notcat = %q", got)
	}
	if got := rig.trendingQuery.Get("max"); got != "32" {
		t.Errorf("max = %q, want 32", got)
	}
}

func TestTrendingKeepsOnlyNewestWithinThirtyDays(t *testing.T) {
	rig := &trendingRig{
		trending: `{"status":"true","feeds":[` + strings.Join([]string{
			feedJSON(1, thirtyDays),                  // exactly 30 days: kept
			feedJSON(2, thirtyDays+1),                // one second older: dropped
			feedJSON(3, 0),                           // fresh
			`{"url":"https://f4/feed","title":"F4"}`, // no publish time: dropped
		}, ",") + `]}`,
	}
	got, err := rig.client(t).Trending(context.Background(), nil, "", 10)
	if err != nil {
		t.Fatal(err)
	}
	if titles(got) != "F1,F3" {
		t.Errorf("kept %s, want F1,F3", titles(got))
	}
}

func TestTrendingStaleOnlyListIsEmpty(t *testing.T) {
	rig := &trendingRig{trending: `{"status":"true","feeds":[` + feedJSON(1, thirtyDays+1) + `]}`}
	got, err := rig.client(t).Trending(context.Background(), nil, "", 10)
	if err != nil || got == nil || len(got) != 0 {
		t.Fatalf("got %+v, %v; want empty non-nil", got, err)
	}
}

func TestTrendingTrimsToMaxInUpstreamOrder(t *testing.T) {
	var feeds []string
	for i := 1; i <= 6; i++ {
		feeds = append(feeds, feedJSON(i, 0))
	}
	rig := &trendingRig{trending: `{"status":"true","feeds":[` + strings.Join(feeds, ",") + `]}`}
	got, err := rig.client(t).Trending(context.Background(), nil, "", 4)
	if err != nil {
		t.Fatal(err)
	}
	if titles(got) != "F1,F2,F3,F4" {
		t.Errorf("kept %s", titles(got))
	}
}

// An empty answer logs one line with the upstream and kept counts, so an
// always-empty Trending never fails silently.
func TestTrendingLogsCountsWhenEmpty(t *testing.T) {
	var buf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&buf, nil))
	prev := slog.Default()
	slog.SetDefault(logger)
	t.Cleanup(func() { slog.SetDefault(prev) })
	rig := &trendingRig{trending: `{"status":"true","feeds":[` + feedJSON(1, thirtyDays+1) + `,` + feedJSON(2, thirtyDays+5) + `]}`}
	got, err := rig.client(t).Trending(context.Background(), nil, "", 10)
	if err != nil || len(got) != 0 {
		t.Fatalf("got %+v, %v", got, err)
	}
	out := buf.String()
	if strings.Count(out, "\n") != 1 || !strings.Contains(out, "trending empty") || !strings.Contains(out, "upstream=2") || !strings.Contains(out, "kept=0") {
		t.Errorf("log = %q", out)
	}
	buf.Reset()
	rig = &trendingRig{trending: `{"status":"true","feeds":[` + feedJSON(1, 0) + `]}`}
	if _, err := rig.client(t).Trending(context.Background(), nil, "", 10); err != nil {
		t.Fatal(err)
	}
	if buf.Len() != 0 {
		t.Errorf("non-empty answer logged: %q", buf.String())
	}
}

func TestTrendingOmitsEmptyFilters(t *testing.T) {
	h, u, _ := capture(`{"status":"true","feeds":[]}`, 200)
	c := newClient(t, h)
	if _, err := c.Trending(context.Background(), nil, "", 30); err != nil {
		t.Fatal(err)
	}
	q := u.Query()
	if _, ok := q["lang"]; ok {
		t.Error("lang sent")
	}
	if _, ok := q["cat"]; ok {
		t.Error("cat sent")
	}
}

func TestCategoriesMapped(t *testing.T) {
	h, u, _ := capture(`{"status":"true","feeds":[{"id":2,"name":"Books"},{"id":1,"name":"Arts"}]}`, 200)
	got, err := newClient(t, h).Categories(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if u.Path != "/categories/list" {
		t.Errorf("path = %q", u.Path)
	}
	want := []podcastindex.Category{{ID: 1, Name: "Arts"}, {ID: 2, Name: "Books"}}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got %+v", got)
	}
}

func TestPodcastByGUID(t *testing.T) {
	h, u, _ := capture(`{"status":"true","feed":{"url":"https://a/feed","title":"A","podcastGuid":"g-1","categories":{"1":"Arts"}}}`, 200)
	got, err := newClient(t, h).PodcastByGUID(context.Background(), "g-1")
	if err != nil {
		t.Fatal(err)
	}
	if u.Path != "/podcasts/byguid" || u.Query().Get("guid") != "g-1" {
		t.Errorf("url = %v", u)
	}
	if got == nil || got.FeedURL != "https://a/feed" || got.Title != "A" || len(got.Categories) != 1 {
		t.Errorf("got %+v", got)
	}
}

func TestPodcastByGUIDNotFound(t *testing.T) {
	for name, tc := range map[string]struct {
		status int
		body   string
	}{
		"400 feed not found":   {400, `{"status":"false","feed":[],"description":"Feed not found"}`},
		"404":                  {404, `{}`},
		"200 empty feed list":  {200, `{"status":"true","feed":[]}`},
		"200 non-podcast":      {200, `{"status":"true","feed":{"url":"https://m/feed","title":"M","medium":"music"}}`},
		"200 no http feed url": {200, `{"status":"true","feed":{"url":"","title":"M"}}`},
	} {
		t.Run(name, func(t *testing.T) {
			h, _, _ := capture(tc.body, tc.status)
			got, err := newClient(t, h).PodcastByGUID(context.Background(), "g")
			if !errors.Is(err, podcastindex.ErrNotFound) || got != nil {
				t.Fatalf("got %+v, %v", got, err)
			}
		})
	}
}

func TestPodcastByFeedURL(t *testing.T) {
	h, u, _ := capture(`{"status":"true","feed":{"url":"https://a/feed","title":"A","podcastGuid":"g-1"}}`, 200)
	got, err := newClient(t, h).PodcastByFeedURL(context.Background(), "https://a/feed?x=1&y=2")
	if err != nil {
		t.Fatal(err)
	}
	if u.Path != "/podcasts/byfeedurl" || u.Query().Get("url") != "https://a/feed?x=1&y=2" {
		t.Errorf("url = %v", u)
	}
	if got == nil || got.FeedURL != "https://a/feed" || got.Title != "A" {
		t.Errorf("got %+v", got)
	}
}

func TestPodcastByFeedURLNotFoundAndBadBody(t *testing.T) {
	for name, tc := range map[string]struct {
		status   int
		body     string
		notFound bool
	}{
		"400 feed not found":  {400, `{"status":"false","feed":[]}`, true},
		"404":                 {404, `{}`, true},
		"200 empty feed list": {200, `{"status":"true","feed":[]}`, true},
		"200 non-podcast":     {200, `{"status":"true","feed":{"url":"https://m/feed","medium":"music"}}`, true},
		"null feed":           {200, `{"status":"true","feed":null}`, false},
		"500":                 {500, `{}`, false},
	} {
		t.Run(name, func(t *testing.T) {
			h, _, _ := capture(tc.body, tc.status)
			got, err := newClient(t, h).PodcastByFeedURL(context.Background(), "https://a/feed")
			if got != nil || errors.Is(err, podcastindex.ErrNotFound) != tc.notFound || (err == nil) {
				t.Fatalf("got %+v, %v", got, err)
			}
		})
	}
}

func TestSearchByPerson(t *testing.T) {
	h, u, _ := capture(`{"status":"true","items":[
	 {"guid":"e1","title":"Ep","enclosureUrl":"https://e/1.mp3","datePublished":1700000000,"duration":600,"image":"https://ei","feedId":42,"feedTitle":"Show","feedImage":"https://fi","feedLanguage":"es","feedUrl":"https://show/feed"},
	 {"guid":"e2","title":"Ep2","feedId":43}]}`, 200)
	got, err := newClient(t, h).SearchByPerson(context.Background(), "Ana Ruiz", 30)
	if err != nil {
		t.Fatal(err)
	}
	if u.Path != "/search/byperson" || u.Query().Get("q") != "Ana Ruiz" || u.Query().Get("max") != "30" {
		t.Errorf("url = %v", u)
	}
	if len(got) != 2 || got[0].GUID != "e1" || got[0].FeedID != 42 || *got[0].FeedURL != "https://show/feed" ||
		*got[0].DurationSeconds != 600 || *got[0].DatePublished != 1700000000 || got[1].EnclosureURL != nil || got[1].FeedURL != nil {
		t.Errorf("got %+v", got)
	}
}

func TestDiscoverEndpointsFailureCategories(t *testing.T) {
	calls := map[string]func(c *podcastindex.Client) error{
		"trending":   func(c *podcastindex.Client) error { _, e := c.Trending(context.Background(), nil, "", 5); return e },
		"categories": func(c *podcastindex.Client) error { _, e := c.Categories(context.Background()); return e },
		"byguid":     func(c *podcastindex.Client) error { _, e := c.PodcastByGUID(context.Background(), "g"); return e },
		"byperson":   func(c *podcastindex.Client) error { _, e := c.SearchByPerson(context.Background(), "x", 5); return e },
	}
	for name, call := range calls {
		for label, tc := range map[string]struct {
			status int
			body   string
			want   string
		}{
			"429":          {429, `{}`, "status 429"},
			"500":          {500, `{}`, "status 500"},
			"status false": {200, `{"status":"false"}`, "decode"},
			"not json":     {200, `<html>`, "decode"},
		} {
			t.Run(name+"/"+label, func(t *testing.T) {
				h, _, _ := capture(tc.body, tc.status)
				err := call(newClient(t, h))
				if !errors.Is(err, podcastindex.ErrUpstream) || errors.Is(err, podcastindex.ErrNotFound) {
					t.Fatalf("err = %v", err)
				}
				if got := podcastindex.FailureCategory(err); got != tc.want {
					t.Errorf("category = %q, want %q", got, tc.want)
				}
			})
		}
	}
}

func TestListEndpointsRejectMissingList(t *testing.T) {
	h, _, _ := capture(`{"status":"true"}`, 200)
	c := newClient(t, h)
	if _, err := c.Trending(context.Background(), nil, "", 5); !errors.Is(err, podcastindex.ErrUpstream) {
		t.Errorf("trending err = %v", err)
	}
	if _, err := c.Categories(context.Background()); !errors.Is(err, podcastindex.ErrUpstream) {
		t.Errorf("categories err = %v", err)
	}
	if _, err := c.SearchByPerson(context.Background(), "x", 5); !errors.Is(err, podcastindex.ErrUpstream) {
		t.Errorf("byperson err = %v", err)
	}
}

func TestPodcastByGUIDNullOrMissingFeedIsDecodeFailure(t *testing.T) {
	for name, body := range map[string]string{
		"null feed":    `{"status":"true","feed":null}`,
		"missing feed": `{"status":"true"}`,
	} {
		t.Run(name, func(t *testing.T) {
			h, _, _ := capture(body, 200)
			got, err := newClient(t, h).PodcastByGUID(context.Background(), "g")
			if errors.Is(err, podcastindex.ErrNotFound) || got != nil || podcastindex.FailureCategory(err) != "decode" {
				t.Fatalf("got %+v, %v (%s)", got, err, podcastindex.FailureCategory(err))
			}
		})
	}
}

func TestNewShowsMapsFeedsAndFiltersLanguage(t *testing.T) {
	h, u, hdr := capture(`{"status":"true","feeds":[
	 {"url":"https://a/feed","title":"A","author":"Au","image":"https://i","language":"es-ES"},
	 {"url":"https://b/feed","title":"B","image":"https://img","language":"CA"},
	 {"url":"https://c/feed","title":"C","language":"en"},
	 {"url":"https://d/feed","title":"","language":"es"},
	 {"url":"ftp://e/feed","title":"E","language":"es"},
	 {"url":"https://a/feed","title":"dup","language":"es"},
	 {"url":"https://f/feed","title":"F","language":""}]}`, 200)
	c := newClient(t, h)

	got, err := c.NewShows(context.Background(), []string{"es", "ca"}, 10)
	if err != nil {
		t.Fatal(err)
	}
	if u.Path != "/recent/newfeeds" {
		t.Errorf("path = %q", u.Path)
	}
	if _, ok := u.Query()["lang"]; ok {
		t.Error("lang sent upstream: recent/newfeeds has no such filter")
	}
	if hdr.Get("X-Auth-Key") != testKey {
		t.Error("request not signed")
	}
	s := func(v string) *string { return &v }
	want := []podcastindex.DiscoverPodcast{
		{FeedURL: "https://a/feed", Title: "A", Author: s("Au"), Artwork: s("https://i"), Language: s("es-ES"), Categories: []podcastindex.Category{}},
		{FeedURL: "https://b/feed", Title: "B", Artwork: s("https://img"), Language: s("CA"), Categories: []podcastindex.Category{}},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got  %+v\nwant %+v", got, want)
	}
}

func TestNewShowsWithoutLanguageKeepsAnyAndCutsToMax(t *testing.T) {
	h, _, _ := capture(`{"status":"true","feeds":[
	 {"url":"https://a/feed","title":"A","language":"es"},
	 {"url":"https://b/feed","title":"B"},
	 {"url":"https://c/feed","title":"C","language":"en"}]}`, 200)
	got, err := newClient(t, h).NewShows(context.Background(), nil, 2)
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 2 || got[0].Title != "A" || got[1].Title != "B" {
		t.Errorf("got %+v", got)
	}
}

func TestNewShowsRejectsMissingListAndFailsLikeTheOthers(t *testing.T) {
	h, _, _ := capture(`{"status":"true"}`, 200)
	if _, err := newClient(t, h).NewShows(context.Background(), nil, 5); err == nil {
		t.Error("missing feeds accepted")
	}
	h, _, _ = capture(`{}`, 429)
	if _, err := newClient(t, h).NewShows(context.Background(), nil, 5); !errors.Is(err, podcastindex.ErrUpstream) {
		t.Errorf("err = %v, want ErrUpstream", err)
	}
}
