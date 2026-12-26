package httpapi

import (
	"context"
	"errors"
	"log/slog"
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
	NewShows(ctx context.Context, langs []string, max int) ([]podcastindex.DiscoverPodcast, error)
	Categories(ctx context.Context) ([]podcastindex.Category, error)
	PodcastByGUID(ctx context.Context, guid string) (*podcastindex.DiscoverPodcast, error)
	PodcastByFeedURL(ctx context.Context, feedURL string) (*podcastindex.DiscoverPodcast, error)
	SearchByPerson(ctx context.Context, q string, max int) ([]podcastindex.PersonEpisode, error)
}

// WithDiscoverer enables the /v1/discover/* routes (trending, categories, new
// shows, home, by person) and GET /v1/podcasts/byguid.
func WithDiscoverer(d Discoverer) Option { return func(c *config) { c.discoverer = d } }

const (
	defaultTrendingMax = 30
	maxTrendingMax     = 50
	maxTrendingLangs   = 3
	maxGUIDRunes       = 200
	personMax          = 30

	trendingCacheTTL = time.Hour
	// trendingEmptyTTL: an empty trending or categories answer is more likely
	// a glitch than the truth, so it is asked again soon.
	trendingEmptyTTL   = 5 * time.Minute
	categoriesCacheTTL = 24 * time.Hour
	newShowsCacheTTL   = time.Hour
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

// Upstream fetch bounds: at most maxDiscoverFetches run at once across all
// discover caches (a request that finds no free slot does not wait), each with
// a deadline. The high-cardinality endpoints (byperson, byguid) may hold at
// most maxCappedFetches of them, so trending and categories always have the
// rest. After a failed refresh of an expired entry that key is not fetched
// again for discoverBackoff. The busy log line is written at most once per
// busyLogWindow.
const (
	maxDiscoverFetches   = 8
	maxCappedFetches     = 6
	busyLogWindow        = time.Minute
	discoverFetchTimeout = 10 * time.Second
	discoverBackoff      = 60 * time.Second
	// blockingSlotWait is how long a blockingStale cache waits for a free fetch
	// slot before it treats the read as not made.
	blockingSlotWait = time.Second
)

var errDiscoverBusy = errors.New("discover: too many upstream fetches in flight")

// fetchGuard holds what the discover caches share: the in-flight slots, the
// per-fetch deadline and the capped failure log.
type fetchGuard struct {
	label   string // names the feature in log lines; "" is "discover"
	slots   chan struct{}
	capped  chan struct{} // slots held by capped caches, at most maxCappedFetches
	timeout time.Duration
	backoff time.Duration
	logger  *slog.Logger
	logCap  *rejectLog
	busyLog *busyLog
}

// busyLog lets one busy line through per busyLogWindow.
type busyLog struct {
	mu   sync.Mutex
	now  func() time.Time
	last time.Time
	seen bool
}

func (l *busyLog) allow() bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	t := l.now()
	if l.seen && t.Sub(l.last) < busyLogWindow {
		return false
	}
	l.last, l.seen = t, true
	return true
}

func newFetchGuard(cfg config) *fetchGuard { return newLabeledFetchGuard(cfg, "discover") }

// newLabeledFetchGuard is a guard with its own slots whose log lines start
// with label (the radio proxy keeps its own budget next to discover's).
func newLabeledFetchGuard(cfg config, label string) *fetchGuard {
	return &fetchGuard{
		label: label,
		slots: make(chan struct{}, maxDiscoverFetches), capped: make(chan struct{}, maxCappedFetches),
		timeout: discoverFetchTimeout, backoff: discoverBackoff,
		logger: cfg.logger, logCap: &rejectLog{now: cfg.now}, busyLog: &busyLog{now: cfg.now},
	}
}

// acquire takes a slot without waiting. A capped caller also needs one of the
// maxCappedFetches capped places.
func (g *fetchGuard) acquire(capped bool) bool {
	if capped {
		select {
		case g.capped <- struct{}{}:
		default:
			return false
		}
	}
	select {
	case g.slots <- struct{}{}:
		return true
	default:
		if capped {
			<-g.capped
		}
		return false
	}
}

// waitFree waits until a fetch slot is free (without keeping it) or ctx or
// deadline ends; the caller then tries acquire again.
func (g *fetchGuard) waitFree(ctx context.Context, deadline <-chan time.Time) bool {
	select {
	case g.slots <- struct{}{}:
		<-g.slots
		return true
	case <-ctx.Done():
		return false
	case <-deadline:
		return false
	}
}

func (g *fetchGuard) release(capped bool) {
	<-g.slots
	if capped {
		<-g.capped
	}
}

// fail logs one failed fetch: fixed category, never the query. Cause lines are
// capped like app-token rejections (rejectLogLimit per rejectLogWindow, then
// one summary line). Busy lines have their own limiter (one per
// busyLogWindow) so they cannot use up the cause cap.
func (g *fetchGuard) fail(endpoint string, err error) {
	label := g.label
	if label == "" {
		label = "discover"
	}
	if errors.Is(err, errDiscoverBusy) {
		if g.busyLog.allow() {
			g.logger.Warn(label+" upstream failed", "endpoint", endpoint, "reason", "busy")
		}
		return
	}
	reason := podcastindex.FailureCategory(err)
	var cat interface{ Category() string }
	if errors.As(err, &cat) {
		reason = cat.Category()
	}
	if log, summary := g.logCap.next(); log {
		g.logger.Warn(label+" upstream failed", "endpoint", endpoint, "reason", reason)
	} else if summary {
		g.logger.Warn(label+" failures suppressed",
			"limit", rejectLogLimit, "window_seconds", int(rejectLogWindow/time.Second))
	}
}

// flightCache is a TTL cache bounded by entry count (the oldest entry is
// evicted when full) with one upstream call in flight per key. An expired
// entry stays until evicted and is served at once while one background fetch
// refreshes it; if that fetch fails the key is left alone for the backoff.
type flightCache[V any] struct {
	mu     sync.Mutex
	name   string // endpoint, for the failure log
	capped bool   // counts against the guard's capped places
	nested bool   // looked up from inside another cache's fetch, which already holds a slot
	// blockingStale, when set, makes an expired entry wait for its refresh and
	// be served stale only if that refresh fails; an entry expired for longer
	// than blockingStale is not served at all (a failed refresh is an error).
	// Stale follows only a read that failed in the request's own attempt: the
	// failure backoff does not suppress the read, and a full guard is waited
	// out (blockingSlotWait) before the entry is served as stale.
	blockingStale time.Duration
	max           int
	now           func() time.Time
	guard         *fetchGuard
	entries       map[string]flightEntry[V]
	calls         map[string]*call[V]
	gen           uint64 // bumped by clear; a fetch started before it is not stored
}

type flightEntry[V any] struct {
	v          V
	stored     time.Time
	expires    time.Time
	retryAfter time.Time // set after a failed refresh
}

type call[V any] struct {
	done chan struct{}
	gen  uint64
	v    V
	err  error
}

func newFlightCache[V any](name string, max int, now func() time.Time, guard *fetchGuard) *flightCache[V] {
	return &flightCache[V]{name: name, max: max, now: now, guard: guard, entries: make(map[string]flightEntry[V]), calls: make(map[string]*call[V])}
}

// do returns the cached value for key. Fresh: as is. Expired: the old value
// with stale true, and a background refresh unless one runs, the key is in
// backoff or no fetch slot is free. Missing: runs fetch (once for all
// concurrent callers of key) and caches its value for the ttl it returns;
// waiting stops with ctx.Err() when ctx ends. Fetches are not tied to any
// caller's context but have the guard's deadline.
func (c *flightCache[V]) do(ctx context.Context, key string, fetch func(context.Context) (V, time.Duration, error)) (v V, stale bool, err error) {
	var slotDeadline <-chan time.Time
	var f *call[V]
	var e flightEntry[V]
	var have, busy bool
	for {
		c.mu.Lock()
		now := c.now()
		e, have = c.entries[key]
		if have && now.Before(e.expires) {
			c.mu.Unlock()
			return e.v, false, nil
		}
		if have && c.blockingStale > 0 && !now.Before(e.expires.Add(c.blockingStale)) {
			have = false
		}
		var running bool
		f, running = c.calls[key]
		busy = false
		// A blocking cache answers stale only after a read that failed in this
		// request's attempt, so the key's failure backoff does not suppress its
		// probing read (requests on the key still share one read).
		inBackoff := have && now.Before(e.retryAfter) && c.blockingStale == 0
		if running || inBackoff {
			c.mu.Unlock()
			break
		}
		if c.nested || c.guard.acquire(c.capped) {
			f, running = &call[V]{done: make(chan struct{}), gen: c.gen}, true
			c.calls[key] = f
			go c.run(context.WithoutCancel(ctx), key, f, fetch)
			c.mu.Unlock()
			break
		}
		c.mu.Unlock()
		if c.blockingStale == 0 {
			busy = true
			break
		}
		// Guard full and nothing failed yet: wait for a slot, bounded by the
		// request and a short deadline, then look at the key again.
		if slotDeadline == nil {
			timer := time.NewTimer(blockingSlotWait)
			defer timer.Stop()
			slotDeadline = timer.C
		}
		if !c.guard.waitFree(ctx, slotDeadline) {
			if ctx.Err() != nil {
				return v, false, ctx.Err()
			}
			busy = true
			break
		}
	}

	if busy {
		c.guard.fail(c.name, errDiscoverBusy)
	}
	if have && (c.blockingStale == 0 || f == nil) {
		return e.v, true, nil
	}
	if have {
		select {
		case <-f.done:
		case <-ctx.Done():
			return v, false, ctx.Err()
		}
		if f.err != nil {
			return e.v, true, nil
		}
		return f.v, false, nil
	}
	if busy {
		return v, false, errDiscoverBusy
	}
	select {
	case <-f.done:
	case <-ctx.Done():
		return v, false, ctx.Err()
	}
	return f.v, false, f.err
}

// clear drops every entry and the result of any fetch already running, and
// stops new callers from joining it: a call that starts after clear returns
// never gets a read that started before it.
func (c *flightCache[V]) clear() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.entries = make(map[string]flightEntry[V])
	c.calls = make(map[string]*call[V])
	c.gen++
}

func (c *flightCache[V]) run(ctx context.Context, key string, f *call[V], fetch func(context.Context) (V, time.Duration, error)) {
	ctx, cancel := context.WithTimeout(ctx, c.guard.timeout)
	defer cancel()
	v, ttl, err := fetch(ctx)
	c.store(key, f, v, ttl, err)
	// State is settled; log once per failed fetch. The slot is freed before
	// the waiters wake, so a caller that sees the answer finds it free.
	if err != nil {
		c.guard.fail(c.name, err)
	}
	if !c.nested {
		c.guard.release(c.capped)
	}
	close(f.done)
}

func (c *flightCache[V]) store(key string, f *call[V], v V, ttl time.Duration, err error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.calls[key] == f { // a flight that started after a clear() is not ours to remove
		delete(c.calls, key)
	}
	now := c.now()
	if f.gen != c.gen {
		// Cleared while it ran: its callers get the answer, the cache does not keep it.
		f.v, f.err = v, err
		return
	}
	if err != nil {
		f.err = err
		if e, ok := c.entries[key]; ok {
			e.retryAfter = now.Add(c.guard.backoff)
			c.entries[key] = e
		}
		return
	}
	f.v = v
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
	newShows   *flightCache[[]discoverPodcast]
	byGUID     *flightCache[*discoverPodcast] // nil value: unknown GUID
	home       *flightCache[[]discoverPodcast]
	byFeedURL  *flightCache[*discoverPodcast] // nil value: unknown feed URL; nested in home
	curated    map[string][]string
	byPerson   *flightCache[personResponse]
}

func registerDiscoverRoutes(mux *http.ServeMux, cfg config) {
	guard := newFetchGuard(cfg)
	h := &discoverHandler{
		cfg:        cfg,
		limit:      newRateLimiter(cfg.rateLimit, cfg.rateWindow, cfg.now),
		trending:   newFlightCache[[]discoverPodcast]("trending", cfg.cacheSize, cfg.now, guard),
		categories: newFlightCache[[]discoverCategory]("categories", cfg.cacheSize, cfg.now, guard),
		newShows:   newFlightCache[[]discoverPodcast]("newshows", cfg.cacheSize, cfg.now, guard),
		byGUID:     newFlightCache[*discoverPodcast]("byguid", cfg.cacheSize, cfg.now, guard),
		byPerson:   newFlightCache[personResponse]("byperson", cfg.cacheSize, cfg.now, guard),
		home:       newFlightCache[[]discoverPodcast]("home", cfg.cacheSize, cfg.now, guard),
		byFeedURL:  newFlightCache[*discoverPodcast]("byfeedurl", cfg.cacheSize, cfg.now, guard),
		curated:    loadCuratedHome(),
	}
	h.byGUID.capped, h.byPerson.capped = true, true
	h.byFeedURL.nested = true
	mux.HandleFunc("GET /v1/discover/trending", h.guard(h.serveTrending))
	mux.HandleFunc("GET /v1/discover/categories", h.guard(h.serveCategories))
	mux.HandleFunc("GET /v1/discover/newshows", h.guard(h.serveNewShows))
	mux.HandleFunc("GET /v1/discover/home", h.guard(h.serveHome))
	mux.HandleFunc("GET /v1/podcasts/byguid", h.guard(h.serveByGUID))
	mux.HandleFunc("GET /v1/discover/byperson", h.guard(h.serveByPerson))
}

// guard applies the per-IP rate limit, shared by the six endpoints, and
// parses the query strictly (malformed pairs are a 400, not silently dropped).
func (h *discoverHandler) guard(next func(http.ResponseWriter, *http.Request, url.Values)) http.HandlerFunc {
	return limitedQuery(h.cfg, h.limit, next)
}

// limitedQuery applies a per-IP rate limit and strict query parsing before
// next.
func limitedQuery(cfg config, limit *rateLimiter, next func(http.ResponseWriter, *http.Request, url.Values)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if ok, retry := limit.allow(clientIP(r, cfg.trustCFIP)); !ok {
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

// respond writes the cache answer. A failure is a 503 (the failed fetch was
// already logged once, with only a fixed category, by the cache); a caller
// that went away is not a failure.
func respond[V any](h *discoverHandler, w http.ResponseWriter, r *http.Request, v V, stale bool, err error, ok func(V) any) {
	if err != nil {
		if r.Context().Err() != nil {
			h.cfg.logger.Debug("discover canceled by client")
			return
		}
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

// parseMax reads the optional max parameter (1 to 50, default 30); ok is false
// after answering 400.
func parseMax(w http.ResponseWriter, query url.Values) (int, bool) {
	return parseMaxBetween(w, query, defaultTrendingMax, maxTrendingMax)
}

// parseMaxBetween reads the optional max parameter (1 to limit, default def).
func parseMaxBetween(w http.ResponseWriter, query url.Values, def, limit int) (int, bool) {
	if _, present := query["max"]; !present {
		return def, true
	}
	n, err := strconv.Atoi(query.Get("max"))
	if err != nil || n < 1 || n > limit {
		badRequest(w, "max must be an integer between 1 and "+strconv.Itoa(limit))
		return 0, false
	}
	return n, true
}

func (h *discoverHandler) serveNewShows(w http.ResponseWriter, r *http.Request, query url.Values) {
	if !single(query, "lang", "max") {
		badRequest(w, "repeated query parameters")
		return
	}
	langs, ok := parseLangs(query.Get("lang"))
	if !ok {
		badRequest(w, "lang must be up to 3 comma-separated language codes of 2 or 3 letters")
		return
	}
	max, ok := parseMax(w, query)
	if !ok || !h.ready(w) {
		return
	}
	key := strings.Join(langs, ",") + "\x00" + strconv.Itoa(max)
	v, stale, err := h.newShows.do(r.Context(), key, func(ctx context.Context) ([]discoverPodcast, time.Duration, error) {
		found, err := h.cfg.discoverer.NewShows(ctx, langs, max)
		out := make([]discoverPodcast, 0, len(found))
		for _, p := range found {
			out = append(out, toDiscoverPodcast(p))
		}
		return out, newShowsCacheTTL, err
	})
	respond(h, w, r, v, stale, err, func(v []discoverPodcast) any { return trendingResponse{Podcasts: v} })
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
	max, ok := parseMax(w, query)
	if !ok || !h.ready(w) {
		return
	}
	key := strings.Join(langs, ",") + "\x00" + cat + "\x00" + strconv.Itoa(max)
	v, stale, err := h.trending.do(r.Context(), key, func(ctx context.Context) ([]discoverPodcast, time.Duration, error) {
		found, err := h.cfg.discoverer.Trending(ctx, langs, cat, max)
		out := make([]discoverPodcast, 0, len(found))
		for _, p := range found {
			out = append(out, toDiscoverPodcast(p))
		}
		ttl := trendingCacheTTL
		if len(out) == 0 {
			ttl = trendingEmptyTTL
		}
		return out, ttl, err
	})
	respond(h, w, r, v, stale, err, func(v []discoverPodcast) any { return trendingResponse{Podcasts: v} })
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
		ttl := categoriesCacheTTL
		if len(out) == 0 {
			ttl = trendingEmptyTTL
		}
		return out, ttl, err
	})
	respond(h, w, r, v, stale, err, func(v []discoverCategory) any { return categoriesResponse{Categories: v} })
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
	respond(h, w, r, v, stale, err, func(v *discoverPodcast) any {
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
	respond(h, w, r, v, stale, err, func(v personResponse) any { return v })
}
