package podcastindex_test

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"reflect"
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

func TestTrendingMapsParamsAndFeeds(t *testing.T) {
	h, u, hdr := capture(`{"status":"true","feeds":[
	 {"url":"https://a/feed","title":"A","author":"Au","image":"https://i","artwork":"https://art","language":"es","categories":{"62":"History","10":"Arts"},"podcastGuid":"g-1","trendScore":58},
	 {"url":"https://b/feed","title":"B","image":"https://img-only","categories":null,"medium":"podcast"},
	 {"url":"https://music/feed","title":"M","medium":"music"},
	 {"url":"ftp://c/feed","title":"C"},
	 {"url":"https://a/feed","title":"dup"}]}`, 200)
	c := newClient(t, h)

	got, err := c.Trending(context.Background(), []string{"es", "ca"}, "62", 7)
	if err != nil {
		t.Fatal(err)
	}
	if u.Path != "/podcasts/trending" {
		t.Errorf("path = %q", u.Path)
	}
	q := u.Query()
	if q.Get("max") != "7" || q.Get("lang") != "es,ca" || q.Get("cat") != "62" {
		t.Errorf("query = %v", q)
	}
	if hdr.Get("X-Auth-Key") != testKey {
		t.Error("request not signed")
	}
	s := func(v string) *string { return &v }
	f := func(v float64) *float64 { return &v }
	want := []podcastindex.DiscoverPodcast{
		{FeedURL: "https://a/feed", Title: "A", Author: s("Au"), Artwork: s("https://art"), Language: s("es"),
			Categories: []podcastindex.Category{{ID: 10, Name: "Arts"}, {ID: 62, Name: "History"}}, PodcastGUID: s("g-1"), TrendScore: f(58)},
		{FeedURL: "https://b/feed", Title: "B", Artwork: s("https://img-only"), Categories: []podcastindex.Category{}},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got  %+v\nwant %+v", got, want)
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
