package httpapi

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"blackholecast/server/internal/podcastindex"
)

// curatedHomeJSON is the curated list for the Home start block: one object,
// language (primary subtag) -> feed URLs in display order. Edit it by pull
// request; it ships with the server.
//
//go:embed curated_home.json
var curatedHomeJSON []byte

const (
	defaultHomeMax = 8
	maxHomeMax     = 20

	homeCacheTTL          = time.Hour
	byFeedURLCacheTTL     = 24 * time.Hour
	byFeedURLMissCacheTTL = time.Hour
)

var homeLang = regexp.MustCompile(`^[a-z]{2,3}$`)

// loadCuratedHome parses the embedded list. It panics on a malformed file: the
// file is part of the binary and a test parses it.
func loadCuratedHome() map[string][]string {
	var m map[string][]string
	if err := json.Unmarshal(curatedHomeJSON, &m); err != nil {
		panic("httpapi: curated_home.json: " + err.Error())
	}
	return m
}

func (h *discoverHandler) serveHome(w http.ResponseWriter, r *http.Request, query url.Values) {
	if !single(query, "lang", "max") {
		badRequest(w, "repeated query parameters")
		return
	}
	lang := strings.ToLower(strings.TrimSpace(query.Get("lang")))
	if lang != "" && !homeLang.MatchString(lang) {
		badRequest(w, "lang must be one language code of 2 or 3 letters")
		return
	}
	max, ok := parseMaxBetween(w, query, defaultHomeMax, maxHomeMax)
	if !ok || !h.ready(w) {
		return
	}
	key := lang + "\x00" + strconv.Itoa(max)
	v, stale, err := h.home.do(r.Context(), key, func(ctx context.Context) ([]discoverPodcast, time.Duration, error) {
		out, err := h.homeSuggestions(ctx, lang, max)
		return out, homeCacheTTL, err
	})
	respond(h, w, r, v, stale, err, func(v []discoverPodcast) any { return trendingResponse{Podcasts: v} })
}

// homeSuggestions returns the curated podcasts of lang that Podcast Index
// knows, in file order, then the filtered trending of lang, without repeating
// a feed URL, at most max. Trending is asked only when curated leaves room; if
// that call fails so does this one (so the stale answer applies).
func (h *discoverHandler) homeSuggestions(ctx context.Context, lang string, max int) ([]discoverPodcast, error) {
	out := make([]discoverPodcast, 0, max)
	seen := map[string]bool{}
	add := func(p discoverPodcast) {
		if len(out) < max && !seen[p.FeedURL] {
			seen[p.FeedURL] = true
			out = append(out, p)
		}
	}
	for _, p := range h.resolveCurated(ctx, h.curated[lang]) {
		add(p)
	}
	if len(out) == max {
		return out, nil
	}
	var langs []string
	if lang != "" {
		langs = []string{lang}
	}
	found, err := h.cfg.discoverer.Trending(ctx, langs, "", max)
	if err != nil {
		return nil, err
	}
	for _, p := range found {
		add(toDiscoverPodcast(p))
	}
	return out, nil
}

// resolveCurated looks every feed URL up (in parallel, cached) and returns
// the podcasts Podcast Index knows, in the order of urls. Unknown feeds and
// failed lookups are skipped.
func (h *discoverHandler) resolveCurated(ctx context.Context, urls []string) []discoverPodcast {
	found := make([]*discoverPodcast, len(urls))
	var wg sync.WaitGroup
	for i, u := range urls {
		wg.Add(1)
		go func() {
			defer wg.Done()
			p, _, err := h.byFeedURL.do(ctx, u, func(ctx context.Context) (*discoverPodcast, time.Duration, error) {
				p, err := h.cfg.discoverer.PodcastByFeedURL(ctx, u)
				if errors.Is(err, podcastindex.ErrNotFound) {
					return nil, byFeedURLMissCacheTTL, nil
				}
				if err != nil {
					return nil, 0, err
				}
				out := toDiscoverPodcast(*p)
				return &out, byFeedURLCacheTTL, nil
			})
			if err == nil {
				found[i] = p
			}
		}()
	}
	wg.Wait()
	out := make([]discoverPodcast, 0, len(urls))
	for _, p := range found {
		if p != nil {
			out = append(out, *p)
		}
	}
	return out
}
