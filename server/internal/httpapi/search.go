package httpapi

import (
	"context"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/podcastindex"
	"blackholecast/server/internal/store"
)

const (
	defaultSearchLimit = 20
	maxSearchLimit     = 50
	maxQueryRunes      = 200

	searchCacheTTL   = 5 * time.Minute
	defaultCacheSize = 500
	// defaultRateLimit is the anonymous per-IP budget of the public routes:
	// 120 a minute, four times the budget of one user, because mobile
	// carriers put many users behind one address (CGNAT).
	defaultRateLimit = 120
	// defaultRejectedLimit is the per-IP budget of requests with a missing or
	// wrong app token (requireToken); unchanged by the CGNAT raise.
	defaultRejectedLimit = 30
	defaultRateWindow    = time.Minute
	maxTrackedClients    = 10000
	evictionSample       = 32
)

// Searcher looks podcasts up by name. *podcastindex.Client implements it.
type Searcher interface {
	SearchByTerm(ctx context.Context, q string, limit int) ([]podcastindex.Podcast, error)
}

type config struct {
	searcher      Searcher
	discoverer    Discoverer
	radio         RadioSource
	radioData     []byte // curated radio list; nil = the embedded one (tests set it)
	submitter     Submitter
	logger        *slog.Logger
	now           func() time.Time
	cacheSize     int
	rateLimit     int
	rejectedLimit int
	rateWindow    time.Duration
	appTokens     []string
	trustCFIP     bool
	commit        string // the full commit of the running build, shown by /health

	store            store.Store
	blobs            store.BlobStore
	announcements    store.AnnouncementStore
	announcementsInv *AnnouncementsInvalidator
	minBuild         store.MinBuildStore
	minBuildInv      *MinBuildInvalidator
	transcripts      TranscriptLimits
	cleanupTime      time.Duration
	mailer           mailer.Mailer
	codePerEmail     int
	codePerIP        int
	codeRateWin      time.Duration
	reviewEmail      string
	reviewCode       string

	shares        store.ShareStore
	shareHost     string // bare lower-case host of the share links
	shareLimits   ShareLimits
	shareImage    *http.Client // fetches covers; nil = the one that refuses private addresses
	appleAppID    string       // "<team id>.<bundle id>"; empty = no apple-app-site-association
	androidPkg    string
	androidPrints []string // upper-case SHA-256 fingerprints; empty = no assetlinks.json

	stats          *errsummary.Counters
	loginMailAlert LoginMailAlerter
}

// Option customizes NewHandler.
type Option func(*config)

// WithSearcher enables GET /v1/search/podcasts. Without it the endpoint
// answers 503 search_unavailable.
func WithSearcher(s Searcher) Option { return func(c *config) { c.searcher = s } }

// WithLogger sets the logger (default slog.Default()). Search queries are
// never logged regardless of the logger.
func WithLogger(l *slog.Logger) Option { return func(c *config) { c.logger = l } }

// WithStats counts every request by response status and route group, and the
// mail, store and app-token failures, in c (see package errsummary). Only
// fixed categories are counted. Without it nothing is counted.
func WithStats(c *errsummary.Counters) Option { return func(cfg *config) { cfg.stats = c } }

// WithCommit sets the commit of the running build that GET /health reports as
// `commit` (the full sha the image was built from). Empty or without it the
// field is left out.
func WithCommit(v string) Option { return func(c *config) { c.commit = v } }

// WithClock injects the time source for cache expiry and rate limiting (tests).
func WithClock(now func() time.Time) Option { return func(c *config) { c.now = now } }

// WithCacheSize bounds the number of cached search answers (default 500).
func WithCacheSize(n int) Option { return func(c *config) { c.cacheSize = n } }

// WithRateLimit sets the per-client-IP budget for the public routes (default
// 120 per minute) and for requests rejected on the app token.
func WithRateLimit(n int, window time.Duration) Option {
	return func(c *config) { c.rateLimit, c.rejectedLimit, c.rateWindow = n, n, window }
}

type errorBody struct {
	Error errorDetail `json:"error"`
}

type errorDetail struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, errorBody{Error: errorDetail{Code: code, Message: message}})
}

type searchResult struct {
	FeedURL      string  `json:"feedUrl"`
	Title        string  `json:"title"`
	Author       *string `json:"author"`
	ImageURL     *string `json:"imageUrl"`
	Description  *string `json:"description"`
	EpisodeCount *int    `json:"episodeCount"`
	Language     *string `json:"language"`
}

type searchResponse struct {
	Results []searchResult `json:"results"`
}

type searchHandler struct {
	cfg   config
	cache *searchCache
	limit *rateLimiter
}

func newSearchHandler(cfg config) *searchHandler {
	return &searchHandler{
		cfg:   cfg,
		cache: newSearchCache(cfg.cacheSize, searchCacheTTL, cfg.now),
		limit: newRateLimiter(cfg.rateLimit, cfg.rateWindow, cfg.now),
	}
}

func (h *searchHandler) serve(w http.ResponseWriter, r *http.Request) {
	if ok, retry := h.limit.allow(clientIP(r, h.cfg.trustCFIP)); !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(retry/time.Second)+1))
		writeError(w, http.StatusTooManyRequests, "rate_limited", "too many requests")
		return
	}

	// URL.Query() silently drops malformed pairs; parse strictly instead.
	query, err := url.ParseQuery(r.URL.RawQuery)
	if err != nil || len(query["q"]) > 1 || len(query["limit"]) > 1 {
		writeError(w, http.StatusBadRequest, "invalid_request", "malformed or repeated query parameters")
		return
	}
	q := strings.TrimSpace(query.Get("q"))
	if n := utf8.RuneCountInString(q); n < 1 || n > maxQueryRunes || !utf8.ValidString(q) {
		writeError(w, http.StatusBadRequest, "invalid_request", "q must be between 1 and 200 characters")
		return
	}
	limit := defaultSearchLimit
	if _, ok := query["limit"]; ok {
		n, err := strconv.Atoi(query.Get("limit"))
		if err != nil || n < 1 || n > maxSearchLimit {
			writeError(w, http.StatusBadRequest, "invalid_request", "limit must be an integer between 1 and 50")
			return
		}
		limit = n
	}

	if h.cfg.searcher == nil {
		writeError(w, http.StatusServiceUnavailable, "search_unavailable", "search is not configured on this server")
		return
	}

	key := cacheKey(q, limit)
	results, ok := h.cache.get(key)
	if !ok {
		found, err := h.cfg.searcher.SearchByTerm(r.Context(), q, limit)
		if err != nil {
			if r.Context().Err() != nil {
				// The caller went away: not an upstream failure, nothing to cache.
				h.cfg.logger.Debug("search canceled by client")
				return
			}
			// Client errors are fixed sanitized categories (no query, no
			// credentials, no URLs); the query itself is never logged.
			h.cfg.logger.Warn("search upstream failed", "err", err)
			writeError(w, http.StatusBadGateway, "search_upstream_failed", "search provider failed")
			return
		}
		results = make([]searchResult, 0, len(found))
		for _, p := range found {
			results = append(results, searchResult{
				FeedURL: p.FeedURL, Title: p.Title, Author: p.Author, ImageURL: p.ImageURL,
				Description: p.Description, EpisodeCount: p.EpisodeCount, Language: p.Language,
			})
		}
		h.cache.put(key, results)
	}
	writeJSON(w, http.StatusOK, searchResponse{Results: results})
}

// cacheKey normalizes the query (case and inner whitespace) plus the limit.
func cacheKey(q string, limit int) string {
	return strings.ToLower(strings.Join(strings.Fields(q), " ")) + "\x00" + strconv.Itoa(limit)
}

// clientIP returns the rate-limit key: IPv4 (and IPv4-mapped IPv6) per
// address, other IPv6 per /64 prefix, since one subscriber typically controls
// a whole /64. With trustCF, a CF-Connecting-IP header that parses as an IP
// replaces the TCP peer; an absent or invalid header falls back to the peer.
func clientIP(r *http.Request, trustCF bool) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	if trustCF {
		// Exactly one value, a bare IP (no zone); anything else uses the peer.
		if vals := r.Header.Values("CF-Connecting-IP"); len(vals) == 1 {
			if a, err := netip.ParseAddr(strings.TrimSpace(vals[0])); err == nil && a.Zone() == "" {
				host = a.String()
			}
		}
	}
	addr, err := netip.ParseAddr(host)
	if err != nil {
		return host
	}
	addr = addr.WithZone("").Unmap()
	if addr.Is6() {
		if p, err := addr.Prefix(64); err == nil {
			return p.String()
		}
	}
	return addr.String()
}

type cacheEntry struct {
	results []searchResult
	stored  time.Time
}

// searchCache is a TTL cache bounded by entry count; when full the oldest
// entry is evicted.
type searchCache struct {
	mu      sync.Mutex
	max     int
	ttl     time.Duration
	now     func() time.Time
	entries map[string]cacheEntry
}

func newSearchCache(max int, ttl time.Duration, now func() time.Time) *searchCache {
	return &searchCache{max: max, ttl: ttl, now: now, entries: make(map[string]cacheEntry)}
}

func (c *searchCache) get(key string) ([]searchResult, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	e, ok := c.entries[key]
	if !ok {
		return nil, false
	}
	if c.now().Sub(e.stored) >= c.ttl {
		delete(c.entries, key)
		return nil, false
	}
	return e.results, true
}

func (c *searchCache) put(key string, results []searchResult) {
	c.mu.Lock()
	defer c.mu.Unlock()
	now := c.now()
	if _, exists := c.entries[key]; !exists && len(c.entries) >= c.max {
		for k, e := range c.entries { // drop expired first
			if now.Sub(e.stored) >= c.ttl {
				delete(c.entries, k)
			}
		}
		if len(c.entries) >= c.max {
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
	}
	c.entries[key] = cacheEntry{results: results, stored: now}
}

type window struct {
	start time.Time
	count int
}

// rateLimiter is a fixed-window counter per client IP with a bounded table.
type rateLimiter struct {
	mu         sync.Mutex
	max        int
	window     time.Duration
	now        func() time.Time
	clients    map[string]*window
	lastSweep  time.Time
	maxClients int
}

func newRateLimiter(max int, w time.Duration, now func() time.Time) *rateLimiter {
	return &rateLimiter{max: max, window: w, now: now, clients: make(map[string]*window), maxClients: maxTrackedClients}
}

// allow reports whether ip may proceed; when not, retry is the time left in
// the current window.
func (l *rateLimiter) allow(ip string) (ok bool, retry time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	win, exists := l.clients[ip]
	if !exists || now.Sub(win.start) >= l.window {
		if !exists && len(l.clients) >= l.maxClients {
			l.prune(now)
		}
		l.clients[ip] = &window{start: now, count: 1}
		return true, 0
	}
	if win.count >= l.max {
		return false, win.start.Add(l.window).Sub(now)
	}
	win.count++
	return true, 0
}

// prune makes room for one more client. Eviction policy: (1) a full sweep of
// expired entries, at most once per window so a flood of new IPs cannot force
// an O(n) scan per request; (2) otherwise evict the first idle entry (one that
// has not hit the limit) found in a bounded sample of the table; (3) only if
// the whole sample is throttled, evict one of those. Throttled clients are
// therefore not reset by churn unless the table is almost entirely throttled.
func (l *rateLimiter) prune(now time.Time) {
	if now.Sub(l.lastSweep) >= l.window {
		l.lastSweep = now
		for ip, w := range l.clients {
			if now.Sub(w.start) >= l.window {
				delete(l.clients, ip)
			}
		}
	}
	for len(l.clients) >= l.maxClients {
		victim, seen := "", 0
		for ip, w := range l.clients {
			if victim == "" {
				victim = ip
			}
			if w.count < l.max || now.Sub(w.start) >= l.window {
				victim = ip
				break
			}
			if seen++; seen >= evictionSample {
				break
			}
		}
		delete(l.clients, victim)
	}
}
