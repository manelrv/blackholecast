package httpapi

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"

	"blackholecast/server/internal/podcastindex"
)

// Discoverer reads Podcast Index discovery data. *podcastindex.Client
// implements it.
type Discoverer interface {
	Trending(ctx context.Context, langs []string, cat string, max int) ([]podcastindex.DiscoverPodcast, error)
	Categories(ctx context.Context) ([]podcastindex.Category, error)
	PodcastByGUID(ctx context.Context, guid string) (*podcastindex.DiscoverPodcast, error)
	SearchByPerson(ctx context.Context, q string, max int) ([]podcastindex.PersonEpisode, error)
}

// WithDiscoverer enables the /v1/discover/* routes and GET /v1/podcasts/byguid.
func WithDiscoverer(d Discoverer) Option { return func(c *config) { c.discoverer = d } }

const (
	defaultTrendingMax = 30
	maxTrendingMax     = 50
	maxTrendingLangs   = 3
	maxGUIDRunes       = 200
	personMax          = 30

	trendingCacheTTL   = time.Hour
	categoriesCacheTTL = 24 * time.Hour
	byGUIDCacheTTL     = 24 * time.Hour
	byGUIDMissCacheTTL = time.Hour
	byPersonCacheTTL   = time.Hour
)

var (
	langSubtag = regexp.MustCompile(`^[a-z]{2,3}$`)
	categoryID = regexp.MustCompile(`^[0-9]{1,4}$`)
)

type discoverCategory struct {
	ID   int    `json:"id"`
	Name string `json:"name"`
}

type discoverPodcast struct {
	FeedURL     string             `json:"feedUrl"`
	Title       string             `json:"title"`
	Author      *string            `json:"author"`
	Artwork     *string            `json:"artwork"`
	Language    *string            `json:"language"`
	Categories  []discoverCategory `json:"categories"`
	PodcastGUID *string            `json:"podcastGuid"`
	TrendScore  *float64           `json:"trendScore"`
}

type trendingResponse struct {
	Podcasts []discoverPodcast `json:"podcasts"`
}

type categoriesResponse struct {
	Categories []discoverCategory `json:"categories"`
}

type personEpisode struct {
	GUID            string  `json:"guid"`
	Title           string  `json:"title"`
	EnclosureURL    *string `json:"enclosureUrl"`
	DatePublished   *int64  `json:"datePublished"`
	DurationSeconds *int    `json:"durationSeconds"`
	Image           *string `json:"image"`
	FeedID          int64   `json:"feedId"`
	FeedTitle       *string `json:"feedTitle"`
	FeedURL         *string `json:"feedUrl"`
	FeedImage       *string `json:"feedImage"`
	FeedLanguage    *string `json:"feedLanguage"`
}

type personPodcast struct {
	FeedID   int64   `json:"feedId"`
	Title    string  `json:"title"`
	FeedURL  *string `json:"feedUrl"`
	ImageURL *string `json:"imageUrl"`
	Language *string `json:"language"`
}

type personResponse struct {
	Podcasts []personPodcast `json:"podcasts"`
	Episodes []personEpisode `json:"episodes"`
}

func toDiscoverPodcast(p podcastindex.DiscoverPodcast) discoverPodcast {
	cats := make([]discoverCategory, 0, len(p.Categories))
	for _, c := range p.Categories {
		cats = append(cats, discoverCategory{ID: c.ID, Name: c.Name})
	}
	return discoverPodcast{
		FeedURL: p.FeedURL, Title: p.Title, Author: p.Author, Artwork: p.Artwork, Language: p.Language,
		Categories: cats, PodcastGUID: p.PodcastGUID, TrendScore: p.TrendScore,
	}
}

func toPersonResponse(eps []podcastindex.PersonEpisode) personResponse {
	out := personResponse{Podcasts: []personPodcast{}, Episodes: make([]personEpisode, 0, len(eps))}
	seen := map[int64]bool{}
	for _, e := range eps {
		out.Episodes = append(out.Episodes, personEpisode{
			GUID: e.GUID, Title: e.Title, EnclosureURL: e.EnclosureURL, DatePublished: e.DatePublished,
			DurationSeconds: e.DurationSeconds, Image: e.Image, FeedID: e.FeedID, FeedTitle: e.FeedTitle,
			FeedURL: e.FeedURL, FeedImage: e.FeedImage, FeedLanguage: e.FeedLanguage,
		})
		if seen[e.FeedID] {
			continue
		}
		seen[e.FeedID] = true
		title := ""
		if e.FeedTitle != nil {
			title = *e.FeedTitle
		}
		out.Podcasts = append(out.Podcasts, personPodcast{
			FeedID: e.FeedID, Title: title, FeedURL: e.FeedURL, ImageURL: e.FeedImage, Language: e.FeedLanguage,
		})
	}
	return out
}

// flightCache is a TTL cache bounded by entry count (the oldest entry is
// evicted when full) with one upstream call in flight per key. Expired entries
// stay until evicted so they can be served stale when upstream fails.
type flightCache[V any] struct {
	mu      sync.Mutex
	max     int
	now     func() time.Time
	entries map[string]flightEntry[V]
	calls   map[string]*call[V]
}

type flightEntry[V any] struct {
	v       V
	stored  time.Time
	expires time.Time
}

type call[V any] struct {
	done     chan struct{}
	v        V
	err      error
	hasStale bool // err != nil and an older answer exists: v is that answer
}

func newFlightCache[V any](max int, now func() time.Time) *flightCache[V] {
	return &flightCache[V]{max: max, now: now, entries: make(map[string]flightEntry[V]), calls: make(map[string]*call[V])}
}

// do returns the fresh cached value for key, or runs fetch (once for all
// concurrent callers of key) and caches its value for the ttl it returns. When
// fetch fails and an older value exists it is returned with stale true and a
// nil error. Waiting stops with ctx.Err() when ctx ends; the shared fetch is
// not tied to any caller's context.
func (c *flightCache[V]) do(ctx context.Context, key string, fetch func(context.Context) (V, time.Duration, error)) (v V, stale bool, err error) {
	c.mu.Lock()
	if e, ok := c.entries[key]; ok && c.now().Before(e.expires) {
		c.mu.Unlock()
		return e.v, false, nil
	}
	f, running := c.calls[key]
	if !running {
		f = &call[V]{done: make(chan struct{})}
		c.calls[key] = f
		go c.run(context.WithoutCancel(ctx), key, f, fetch)
	}
	c.mu.Unlock()

	select {
	case <-f.done:
	case <-ctx.Done():
		return v, false, ctx.Err()
	}
	if f.err != nil && !f.hasStale {
		return v, false, f.err
	}
	return f.v, f.err != nil, nil
}

func (c *flightCache[V]) run(ctx context.Context, key string, f *call[V], fetch func(context.Context) (V, time.Duration, error)) {
	v, ttl, err := fetch(ctx)
	c.mu.Lock()
	defer c.mu.Unlock()
	defer close(f.done)
	delete(c.calls, key)
	if err != nil {
		f.err = err
		if e, ok := c.entries[key]; ok {
			f.v, f.hasStale = e.v, true
		}
		return
	}
	f.v = v
	now := c.now()
	if _, exists := c.entries[key]; !exists && len(c.entries) >= c.max {
		var oldestKey string
		var oldest time.Time
		first := true
		for k, e := range c.entries {
			if first || e.stored.Before(oldest) {
				oldestKey, oldest, first = k, e.stored, false
			}
		}
		delete(c.entries, oldestKey)
	}
	c.entries[key] = flightEntry[V]{v: v, stored: now, expires: now.Add(ttl)}
}

type discoverHandler struct {
	cfg        config
	limit      *rateLimiter
	trending   *flightCache[[]discoverPodcast]
	categories *flightCache[[]discoverCategory]
	byGUID     *flightCache[*discoverPodcast] // nil value: unknown GUID
	byPerson   *flightCache[personResponse]
}

func registerDiscoverRoutes(mux *http.ServeMux, cfg config) {
	h := &discoverHandler{
		cfg:        cfg,
		limit:      newRateLimiter(cfg.rateLimit, cfg.rateWindow, cfg.now),
		trending:   newFlightCache[[]discoverPodcast](cfg.cacheSize, cfg.now),
		categories: newFlightCache[[]discoverCategory](cfg.cacheSize, cfg.now),
		byGUID:     newFlightCache[*discoverPodcast](cfg.cacheSize, cfg.now),
		byPerson:   newFlightCache[personResponse](cfg.cacheSize, cfg.now),
	}
	mux.HandleFunc("GET /v1/discover/trending", h.guard(h.serveTrending))
	mux.HandleFunc("GET /v1/discover/categories", h.guard(h.serveCategories))
	mux.HandleFunc("GET /v1/podcasts/byguid", h.guard(h.serveByGUID))
	mux.HandleFunc("GET /v1/discover/byperson", h.guard(h.serveByPerson))
}

// guard applies the per-IP rate limit, shared by the four endpoints, and
// parses the query strictly (malformed pairs are a 400, not silently dropped).
func (h *discoverHandler) guard(next func(http.ResponseWriter, *http.Request, url.Values)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if ok, retry := h.limit.allow(clientIP(r, h.cfg.trustCFIP)); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry/time.Second)+1))
			writeError(w, http.StatusTooManyRequests, "rate_limited", "too many requests")
			return
		}
		query, err := url.ParseQuery(r.URL.RawQuery)
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "malformed query parameters")
			return
		}
		next(w, r, query)
	}
}

// single rejects keys that appear more than once.
func single(query url.Values, keys ...string) bool {
	for _, k := range keys {
		if len(query[k]) > 1 {
			return false
		}
	}
	return true
}

// ready reports whether Podcast Index is configured; else it answers 503.
func (h *discoverHandler) ready(w http.ResponseWriter) bool {
	if h.cfg.discoverer == nil {
		writeError(w, http.StatusServiceUnavailable, "discover_unavailable", "discovery is not configured on this server")
		return false
	}
	return true
}

// respond writes the cache answer. A failure carries only a fixed category in
// the log (never the parameters) and is a 503; a caller that went away is not
// a failure.
func respond[V any](h *discoverHandler, w http.ResponseWriter, r *http.Request, endpoint string, v V, stale bool, err error, ok func(V) any) {
	if err != nil {
		if r.Context().Err() != nil {
			h.cfg.logger.Debug("discover canceled by client")
			return
		}
		h.cfg.logger.Warn("discover upstream failed", "endpoint", endpoint, "reason", podcastindex.FailureCategory(err))
		writeError(w, http.StatusServiceUnavailable, "discover_upstream_failed", "discovery provider failed")
		return
	}
	if stale {
		w.Header().Set("X-Cache", "stale")
	}
	body := ok(v)
	if body == nil {
		writeError(w, http.StatusNotFound, "not_found", "unknown podcast guid")
		return
	}
	writeJSON(w, http.StatusOK, body)
}

func parseLangs(raw string) ([]string, bool) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil, true
	}
	parts := strings.Split(raw, ",")
	if len(parts) > maxTrendingLangs {
		return nil, false
	}
	set := map[string]bool{}
	for _, p := range parts {
		p = strings.ToLower(strings.TrimSpace(p))
		if !langSubtag.MatchString(p) {
			return nil, false
		}
		set[p] = true
	}
	langs := make([]string, 0, len(set))
	for l := range set {
		langs = append(langs, l)
	}
	sort.Strings(langs)
	return langs, true
}

func (h *discoverHandler) serveTrending(w http.ResponseWriter, r *http.Request, query url.Values) {
	if !single(query, "lang", "cat", "max") {
		badRequest(w, "repeated query parameters")
		return
	}
	langs, ok := parseLangs(query.Get("lang"))
	if !ok {
		badRequest(w, "lang must be up to 3 comma-separated language codes of 2 or 3 letters")
		return
	}
	cat := strings.TrimSpace(query.Get("cat"))
	if cat != "" && !categoryID.MatchString(cat) {
		badRequest(w, "cat must be a category id")
		return
	}
	max := defaultTrendingMax
	if _, present := query["max"]; present {
		n, err := strconv.Atoi(query.Get("max"))
		if err != nil || n < 1 || n > maxTrendingMax {
			badRequest(w, "max must be an integer between 1 and 50")
			return
		}
		max = n
	}
	if !h.ready(w) {
		return
	}
	key := strings.Join(langs, ",") + "\x00" + cat + "\x00" + strconv.Itoa(max)
	v, stale, err := h.trending.do(r.Context(), key, func(ctx context.Context) ([]discoverPodcast, time.Duration, error) {
		found, err := h.cfg.discoverer.Trending(ctx, langs, cat, max)
		out := make([]discoverPodcast, 0, len(found))
		for _, p := range found {
			out = append(out, toDiscoverPodcast(p))
		}
		return out, trendingCacheTTL, err
	})
	respond(h, w, r, "trending", v, stale, err, func(v []discoverPodcast) any { return trendingResponse{Podcasts: v} })
}

func (h *discoverHandler) serveCategories(w http.ResponseWriter, r *http.Request, _ url.Values) {
	if !h.ready(w) {
		return
	}
	v, stale, err := h.categories.do(r.Context(), "", func(ctx context.Context) ([]discoverCategory, time.Duration, error) {
		found, err := h.cfg.discoverer.Categories(ctx)
		out := make([]discoverCategory, 0, len(found))
		for _, c := range found {
			out = append(out, discoverCategory{ID: c.ID, Name: c.Name})
		}
		return out, categoriesCacheTTL, err
	})
	respond(h, w, r, "categories", v, stale, err, func(v []discoverCategory) any { return categoriesResponse{Categories: v} })
}

func validPodcastGUID(s string) bool {
	if n := utf8.RuneCountInString(s); n < 1 || n > maxGUIDRunes || !utf8.ValidString(s) {
		return false
	}
	for _, c := range s {
		if unicode.IsSpace(c) || unicode.IsControl(c) {
			return false
		}
	}
	return true
}

func (h *discoverHandler) serveByGUID(w http.ResponseWriter, r *http.Request, query url.Values) {
	guid := strings.TrimSpace(query.Get("guid"))
	if !single(query, "guid") || !validPodcastGUID(guid) {
		badRequest(w, "guid must be 1 to 200 characters with no whitespace")
		return
	}
	if !h.ready(w) {
		return
	}
	v, stale, err := h.byGUID.do(r.Context(), guid, func(ctx context.Context) (*discoverPodcast, time.Duration, error) {
		p, err := h.cfg.discoverer.PodcastByGUID(ctx, guid)
		if errors.Is(err, podcastindex.ErrNotFound) {
			return nil, byGUIDMissCacheTTL, nil
		}
		if err != nil {
			return nil, 0, err
		}
		out := toDiscoverPodcast(*p)
		return &out, byGUIDCacheTTL, nil
	})
	respond(h, w, r, "byguid", v, stale, err, func(v *discoverPodcast) any {
		if v == nil {
			return nil
		}
		return v
	})
}

func (h *discoverHandler) serveByPerson(w http.ResponseWriter, r *http.Request, query url.Values) {
	q := strings.TrimSpace(query.Get("q"))
	if n := utf8.RuneCountInString(q); !single(query, "q") || n < 1 || n > maxQueryRunes || !utf8.ValidString(q) {
		badRequest(w, "q must be between 1 and 200 characters")
		return
	}
	if !h.ready(w) {
		return
	}
	key := strings.ToLower(strings.Join(strings.Fields(q), " "))
	v, stale, err := h.byPerson.do(r.Context(), key, func(ctx context.Context) (personResponse, time.Duration, error) {
		found, err := h.cfg.discoverer.SearchByPerson(ctx, q, personMax)
		return toPersonResponse(found), byPersonCacheTTL, err
	})
	respond(h, w, r, "byperson", v, stale, err, func(v personResponse) any { return v })
}
