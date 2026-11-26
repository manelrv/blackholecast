package podcastindex_test

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/podcastindex"
)

const feedURL = "https://feeds.example.com/show.xml?x=1&y=a b"

func wantAuth(t *testing.T, r *http.Request) {
	t.Helper()
	sum := sha1.Sum([]byte(testKey + testSecret + "1613713388"))
	if g := r.Header.Get("X-Auth-Key"); g != testKey {
		t.Errorf("X-Auth-Key = %q", g)
	}
	if g := r.Header.Get("X-Auth-Date"); g != "1613713388" {
		t.Errorf("X-Auth-Date = %q", g)
	}
	if g := r.Header.Get("Authorization"); g != hex.EncodeToString(sum[:]) {
		t.Errorf("Authorization = %q", g)
	}
	if g := r.Header.Get("User-Agent"); g != "BlackholeCast-server/test" {
		t.Errorf("User-Agent = %q", g)
	}
}

func TestFeedKnownSendsAuthAndURL(t *testing.T) {
	var method, path, got string
	c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		wantAuth(t, r)
		method, path, got = r.Method, r.URL.Path, r.URL.Query().Get("url")
		_, _ = w.Write([]byte(`{"status":"true","feed":{"id":1,"url":"https://feeds.example.com/show.xml"}}`))
	}))
	known, err := c.FeedKnown(context.Background(), feedURL)
	if err != nil || !known {
		t.Fatalf("known = %v, err = %v", known, err)
	}
	if method != "GET" || path != "/podcasts/byfeedurl" || got != feedURL {
		t.Errorf("request = %s %s url=%q", method, path, got)
	}
}

func TestFeedKnownNotFound(t *testing.T) {
	for name, body := range map[string]string{
		"status false":      `{"status":"false","feed":[],"description":"Feed url not found."}`,
		"status false obj":  `{"status":"false","feed":{}}`,
		"status false only": `{"status":"false"}`,
		"status false bool": `{"status":false,"feed":[]}`,
	} {
		t.Run(name, func(t *testing.T) {
			c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte(body)) }))
			known, err := c.FeedKnown(context.Background(), feedURL)
			if err != nil || known {
				t.Fatalf("known = %v, err = %v; want false, nil", known, err)
			}
		})
	}
}

// Anything that is not the documented found or not-found envelope is an
// upstream failure: the caller must not add a feed on a guess.
func TestFeedKnownMalformedIsAnError(t *testing.T) {
	for name, body := range map[string]string{
		"true empty list":  `{"status":"true","feed":[]}`,
		"true empty obj":   `{"status":"true","feed":{}}`,
		"true null":        `{"status":"true","feed":null}`,
		"true missing":     `{"status":"true"}`,
		"true string feed": `{"status":"true","feed":"x"}`,
		"no status":        `{"feed":{"id":1}}`,
		"empty object":     `{}`,
		"json list":        `[]`,
		"json null":        `null`,
		"odd status":       `{"status":"maybe","feed":[]}`,
		"status number":    `{"status":1,"feed":{"id":1}}`,
	} {
		t.Run(name, func(t *testing.T) {
			c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte(body)) }))
			known, err := c.FeedKnown(context.Background(), feedURL)
			if known || !errors.Is(err, podcastindex.ErrUpstream) {
				t.Fatalf("known = %v, err = %v; want false, ErrUpstream", known, err)
			}
		})
	}
}

func TestFailureCategory(t *testing.T) {
	timeoutC := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { <-r.Context().Done() }),
		podcastindex.WithTimeout(50*time.Millisecond))
	_, errTimeout := timeoutC.FeedKnown(context.Background(), feedURL)
	dead := httptest.NewServer(http.NotFoundHandler())
	dead.Close()
	_, errNet := podcastindex.New(testKey, testSecret, podcastindex.WithBaseURL(dead.URL)).FeedKnown(context.Background(), feedURL)
	_, errRedir := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/x", 302) })).FeedKnown(context.Background(), feedURL)
	_, err503 := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(503) })).FeedKnown(context.Background(), feedURL)
	_, errDec := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("nope")) })).FeedKnown(context.Background(), feedURL)
	for want, err := range map[string]error{
		"timeout": errTimeout, "network": errNet, "redirect": errRedir, "status 503": err503, "decode": errDec,
		"other": errors.New("boom https://secret.example"), "none": nil,
	} {
		if got := podcastindex.FailureCategory(err); got != want {
			t.Errorf("FailureCategory(%v) = %q, want %q", err, got, want)
		}
	}
}

func TestFeedKnownFailures(t *testing.T) {
	for name, h := range map[string]http.HandlerFunc{
		"500":      func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(500) },
		"401":      func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(401) },
		"redirect": func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/x", 302) },
		"not json": func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("nope")) },
	} {
		t.Run(name, func(t *testing.T) {
			_, err := newClient(t, h).FeedKnown(context.Background(), feedURL)
			if !errors.Is(err, podcastindex.ErrUpstream) {
				t.Fatalf("err = %v", err)
			}
			if strings.Contains(err.Error(), "feeds.example.com") || strings.Contains(err.Error(), testSecret) {
				t.Errorf("error leaks: %v", err)
			}
		})
	}
}

func TestAddFeedSendsAuthAndURL(t *testing.T) {
	var method, path, got string
	c := newClient(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		wantAuth(t, r)
		method, path, got = r.Method, r.URL.Path, r.URL.Query().Get("url")
		_, _ = w.Write([]byte(`{"status":"true","description":"Feed added","feedId":5}`))
	}))
	if err := c.AddFeed(context.Background(), feedURL); err != nil {
		t.Fatal(err)
	}
	if method != "POST" || path != "/add/byfeedurl" || got != feedURL {
		t.Errorf("request = %s %s url=%q", method, path, got)
	}
}

func TestAddFeedFailures(t *testing.T) {
	for name, h := range map[string]http.HandlerFunc{
		"500": func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(500) },
		"403": func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(403) },
		"status false": func(w http.ResponseWriter, _ *http.Request) {
			_, _ = w.Write([]byte(`{"status":"false","description":"x"}`))
		},
		"not json": func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("nope")) },
		"redirect": func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/x", 302) },
	} {
		t.Run(name, func(t *testing.T) {
			err := newClient(t, h).AddFeed(context.Background(), feedURL)
			if !errors.Is(err, podcastindex.ErrUpstream) {
				t.Fatalf("err = %v", err)
			}
		})
	}
}

func TestSubmitterUsesReadForLookupAndWriteForAdd(t *testing.T) {
	var seen []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seen = append(seen, r.Header.Get("X-Auth-Key")+" "+r.Method+" "+r.URL.Path)
		if r.Method == "GET" {
			_, _ = w.Write([]byte(`{"status":"false","feed":[]}`))
			return
		}
		_, _ = w.Write([]byte(`{"status":"true"}`))
	}))
	t.Cleanup(srv.Close)
	read := podcastindex.New("READKEY", testSecret, podcastindex.WithBaseURL(srv.URL))
	write := podcastindex.New("WRITEKEY", testSecret, podcastindex.WithBaseURL(srv.URL))
	s := podcastindex.NewSubmitter(read, write)
	known, err := s.FeedKnown(context.Background(), feedURL)
	if err != nil || known {
		t.Fatal(known, err)
	}
	if err := s.AddFeed(context.Background(), feedURL); err != nil {
		t.Fatal(err)
	}
	want := []string{"READKEY GET /podcasts/byfeedurl", "WRITEKEY POST /add/byfeedurl"}
	if strings.Join(seen, "|") != strings.Join(want, "|") {
		t.Errorf("seen = %v, want %v", seen, want)
	}
}
