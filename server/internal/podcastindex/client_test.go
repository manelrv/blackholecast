package podcastindex_test

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"errors"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/podcastindex"
)

const (
	testKey    = "TESTKEY123"
	testSecret = "test-secret-value-never-real"
)

var fixedNow = time.Unix(1613713388, 500_000_000).UTC()

func newClient(t *testing.T, h http.Handler, opts ...podcastindex.Option) *podcastindex.Client {
	t.Helper()
	srv := httptest.NewServer(h)
	t.Cleanup(srv.Close)
	base := []podcastindex.Option{
		podcastindex.WithBaseURL(srv.URL),
		podcastindex.WithClock(func() time.Time { return fixedNow }),
		podcastindex.WithUserAgent("BlackholeCast-server/test"),
	}
	return podcastindex.New(testKey, testSecret, append(base, opts...)...)
}

func TestSearchSendsDocumentedAuthHeaders(t *testing.T) {
	var got http.Header
	var gotPath string
	var gotQuery map[string][]string
	c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got = r.Header.Clone()
		gotPath = r.URL.Path
		gotQuery = r.URL.Query()
		_, _ = w.Write([]byte(`{"status":"true","feeds":[]}`))
	}))

	if _, err := c.SearchByTerm(context.Background(), "batman university", 7); err != nil {
		t.Fatal(err)
	}

	sum := sha1.Sum([]byte(testKey + testSecret + "1613713388"))
	wantAuth := hex.EncodeToString(sum[:])
	if g := got.Get("X-Auth-Key"); g != testKey {
		t.Errorf("X-Auth-Key = %q", g)
	}
	if g := got.Get("X-Auth-Date"); g != "1613713388" {
		t.Errorf("X-Auth-Date = %q, want 1613713388", g)
	}
	if g := got.Get("Authorization"); g != wantAuth {
		t.Errorf("Authorization = %q, want %q", g, wantAuth)
	}
	if g := got.Get("User-Agent"); g != "BlackholeCast-server/test" {
		t.Errorf("User-Agent = %q", g)
	}
	if gotPath != "/search/byterm" {
		t.Errorf("path = %q", gotPath)
	}
	if gotQuery["q"][0] != "batman university" || gotQuery["max"][0] != "7" {
		t.Errorf("query = %v", gotQuery)
	}
}

func TestSearchMapsDropsAndDeduplicates(t *testing.T) {
	body := `{"status":"true","count":6,"feeds":[
	 {"url":"https://a.example/feed","title":"A","author":"Au","image":"https://a.example/i.png","artwork":"https://a.example/art.png","description":"Da","episodeCount":12,"language":"en"},
	 {"url":"https://a.example/feed","title":"A dup"},
	 {"url":"ftp://b.example/feed","title":"B ftp"},
	 {"url":"","title":"C empty"},
	 {"url":"http://d.example/feed","title":"D","author":"","image":"","artwork":"https://d.example/art.png","description":"","language":""},
	 {"url":"javascript:alert(1)","title":"E"}
	]}`
	c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(body))
	}))

	res, err := c.SearchByTerm(context.Background(), "x", 20)
	if err != nil {
		t.Fatal(err)
	}
	if len(res) != 2 {
		t.Fatalf("len = %d, want 2: %+v", len(res), res)
	}
	a := res[0]
	if a.FeedURL != "https://a.example/feed" || a.Title != "A" || a.Author == nil || *a.Author != "Au" ||
		a.ImageURL == nil || *a.ImageURL != "https://a.example/i.png" ||
		a.Description == nil || *a.Description != "Da" ||
		a.EpisodeCount == nil || *a.EpisodeCount != 12 || a.Language == nil || *a.Language != "en" {
		t.Errorf("a = %+v", a)
	}
	d := res[1]
	if d.FeedURL != "http://d.example/feed" || d.Author != nil || d.Description != nil || d.Language != nil || d.EpisodeCount != nil {
		t.Errorf("d = %+v (empty strings must map to nil)", d)
	}
	if d.ImageURL == nil || *d.ImageURL != "https://d.example/art.png" {
		t.Errorf("d.ImageURL should fall back to artwork: %+v", d.ImageURL)
	}
}

func TestSearchUpstreamStatusError(t *testing.T) {
	c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		http.Error(w, "boom "+testSecret, http.StatusInternalServerError)
	}))
	_, err := c.SearchByTerm(context.Background(), "secretquery", 20)
	if !errors.Is(err, podcastindex.ErrUpstream) {
		t.Fatalf("err = %v, want ErrUpstream", err)
	}
	assertClean(t, err.Error())
}

func TestSearchInvalidJSONIsUpstreamError(t *testing.T) {
	c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte("not json"))
	}))
	if _, err := c.SearchByTerm(context.Background(), "x", 20); !errors.Is(err, podcastindex.ErrUpstream) {
		t.Fatalf("err = %v", err)
	}
}

func TestSearchTimeout(t *testing.T) {
	release := make(chan struct{})
	c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		<-release
	}), podcastindex.WithTimeout(50*time.Millisecond))
	t.Cleanup(func() { close(release) })

	_, err := c.SearchByTerm(context.Background(), "secretquery", 20)
	if !errors.Is(err, podcastindex.ErrUpstream) {
		t.Fatalf("err = %v, want ErrUpstream", err)
	}
	assertClean(t, err.Error())
}

func TestDefaultTimeoutIsTenSeconds(t *testing.T) {
	if podcastindex.DefaultTimeout != 10*time.Second {
		t.Fatalf("DefaultTimeout = %v", podcastindex.DefaultTimeout)
	}
}

func assertClean(t *testing.T, s string) {
	t.Helper()
	for _, bad := range []string{testSecret, "secretquery", strconv.Itoa(1613713388)} {
		if strings.Contains(s, bad) {
			t.Errorf("error %q leaks %q", s, bad)
		}
	}
}

func TestSearchRejectsInvalidEnvelope(t *testing.T) {
	bodies := map[string]string{
		"missing feeds":    `{"status":"true"}`,
		"null feeds":       `{"status":"true","feeds":null}`,
		"status false":     `{"status":"false","feeds":[],"description":"Invalid API key"}`,
		"missing status":   `{"feeds":[]}`,
		"empty object":     `{}`,
		"feeds not a list": `{"status":"true","feeds":{}}`,
	}
	for name, body := range bodies {
		t.Run(name, func(t *testing.T) {
			c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				_, _ = w.Write([]byte(body))
			}))
			if _, err := c.SearchByTerm(context.Background(), "x", 20); !errors.Is(err, podcastindex.ErrUpstream) {
				t.Fatalf("err = %v, want ErrUpstream", err)
			}
		})
	}
}

func TestSearchAcceptsEmptyFeedsWithSuccessStatus(t *testing.T) {
	for _, status := range []string{`"true"`, `true`} {
		c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			_, _ = w.Write([]byte(`{"status":` + status + `,"feeds":[],"count":0}`))
		}))
		res, err := c.SearchByTerm(context.Background(), "x", 20)
		if err != nil || len(res) != 0 {
			t.Fatalf("status %s: res=%v err=%v", status, res, err)
		}
	}
}
