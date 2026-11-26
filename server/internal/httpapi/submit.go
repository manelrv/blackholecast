package httpapi

import (
	"context"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"blackholecast/server/internal/store"
)

const (
	submitPerUserPerDay = 20
	submitWindow        = 24 * time.Hour
	submitCacheTTL      = 24 * time.Hour
	maxSubmitCache      = 10000
	maxSubmitUsers      = 10000
	maxSubmitBody       = 4 << 10
)

// Submitter asks Podcast Index whether a feed is indexed and adds it.
// *podcastindex.Submitter implements it.
type Submitter interface {
	FeedKnown(ctx context.Context, feedURL string) (bool, error)
	AddFeed(ctx context.Context, feedURL string) error
}

// WithSubmitter enables POST /v1/podcasts/submit. Without it the endpoint
// answers 503 submission_unavailable.
func WithSubmitter(s Submitter) Option { return func(c *config) { c.submitter = s } }

// secretQueryNames are query parameter names (lower case) that suggest a
// credential; a feed URL carrying one is never submitted.
var secretQueryNames = map[string]bool{
	"token": true, "key": true, "auth": true, "secret": true, "sig": true,
	"signature": true, "password": true, "pass": true, "user": true, "uid": true, "id_token": true,
}

// validSubmitURL is validFeedURL (http or https, no userinfo, no control
// characters, at most 2048 bytes) plus: no query parameter whose name is in
// secretQueryNames, compared case-insensitively after percent-decoding.
func validSubmitURL(s string) bool {
	if !validFeedURL(s) {
		return false
	}
	u, err := url.Parse(s)
	if err != nil {
		return false
	}
	for _, pair := range strings.FieldsFunc(u.RawQuery, func(r rune) bool { return r == '&' || r == ';' }) {
		name, _, _ := strings.Cut(pair, "=")
		if dec, err := url.QueryUnescape(name); err == nil {
			name = dec
		}
		if secretQueryNames[strings.ToLower(name)] {
			return false
		}
	}
	return true
}

type submitRequest struct {
	FeedURL string `json:"feed_url"`
}

type submitResponse struct {
	Status string `json:"status"`
}

type submitCacheEntry struct {
	status string
	stored time.Time
}

// submissions holds the only state of the feature, in memory: a 24 h cache of
// recently answered feed URLs (not tied to any user) and a per-user list of
// the times of submissions that reached Podcast Index add (the rate limit).
// Nothing records which user submitted which URL, and nothing survives a
// restart.
type submissions struct {
	mu    sync.Mutex
	cache map[string]submitCacheEntry
	users map[string][]time.Time
}

func newSubmissions() *submissions {
	return &submissions{cache: make(map[string]submitCacheEntry), users: make(map[string][]time.Time)}
}

func (s *submissions) cached(url string, now time.Time) (string, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	e, ok := s.cache[url]
	if !ok {
		return "", false
	}
	if now.Sub(e.stored) >= submitCacheTTL {
		delete(s.cache, url)
		return "", false
	}
	return e.status, true
}

func (s *submissions) remember(url, status string, now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, exists := s.cache[url]; !exists && len(s.cache) >= maxSubmitCache {
		var oldestKey string
		var oldest time.Time
		first := true
		for k, e := range s.cache {
			if now.Sub(e.stored) >= submitCacheTTL {
				delete(s.cache, k)
				continue
			}
			if first || e.stored.Before(oldest) {
				oldestKey, oldest, first = k, e.stored, false
			}
		}
		if len(s.cache) >= maxSubmitCache {
			delete(s.cache, oldestKey)
		}
	}
	s.cache[url] = submitCacheEntry{status: status, stored: now}
}

// reserve records one submission for the user when fewer than the daily
// maximum fall in the rolling window; otherwise it reports the time left
// until the oldest one leaves the window.
func (s *submissions) reserve(user string, now time.Time) (ok bool, retry time.Duration) {
	s.mu.Lock()
	defer s.mu.Unlock()
	times := s.users[user]
	keep := times[:0]
	for _, t := range times {
		if now.Sub(t) < submitWindow {
			keep = append(keep, t)
		}
	}
	if len(keep) >= submitPerUserPerDay {
		s.users[user] = keep
		return false, keep[0].Add(submitWindow).Sub(now)
	}
	if len(keep) == 0 && len(s.users) >= maxSubmitUsers {
		for u, ts := range s.users {
			if len(ts) == 0 || now.Sub(ts[len(ts)-1]) >= submitWindow {
				delete(s.users, u)
			}
		}
	}
	s.users[user] = append(keep, now)
	return true, 0
}

func (a *accounts) submitPodcast(w http.ResponseWriter, r *http.Request, sess store.Session) {
	var body submitRequest
	if !decodeBodyLimit(w, r, &body, maxSubmitBody) {
		return
	}
	if !validSubmitURL(body.FeedURL) {
		badRequest(w, "feed_url must be an http or https URL without credentials")
		return
	}
	sub := a.cfg.submitter
	if sub == nil {
		writeError(w, http.StatusServiceUnavailable, "submission_unavailable", "submission is not configured on this server")
		return
	}
	now := a.cfg.now
	if status, ok := a.subs.cached(body.FeedURL, now()); ok {
		writeJSON(w, http.StatusOK, submitResponse{Status: status})
		return
	}
	// Only the operation is logged: error text can embed the feed URL (which
	// can be private) or addresses. 503, not 502: Cloudflare replaces 502 bodies.
	unavailable := func(op string) {
		if r.Context().Err() != nil {
			return
		}
		a.cfg.logger.Warn("podcast submission upstream failed", "op", op)
		writeError(w, http.StatusServiceUnavailable, "submission_unavailable", "podcast submission failed")
	}
	known, err := sub.FeedKnown(r.Context(), body.FeedURL)
	if err != nil {
		unavailable("lookup")
		return
	}
	if known {
		a.subs.remember(body.FeedURL, "known", now())
		writeJSON(w, http.StatusOK, submitResponse{Status: "known"})
		return
	}
	if ok, retry := a.subs.reserve(sess.UserID, now()); !ok {
		writeRetry(w, retry)
		return
	}
	if err := sub.AddFeed(r.Context(), body.FeedURL); err != nil {
		unavailable("add")
		return
	}
	a.subs.remember(body.FeedURL, "submitted", now())
	writeJSON(w, http.StatusOK, submitResponse{Status: "submitted"})
}
