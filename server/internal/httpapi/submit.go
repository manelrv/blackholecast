package httpapi

import (
	"container/list"
	"context"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
	"unicode"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/podcastindex"
	"blackholecast/server/internal/store"
)

const (
	submitPerUserPerDay = 20
	lookupPerUserPerDay = 100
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
// credential or a signed URL; a feed URL carrying one is never submitted.
var secretQueryNames = map[string]bool{
	"token": true, "key": true, "auth": true, "secret": true, "sig": true,
	"signature": true, "password": true, "pass": true, "user": true, "uid": true, "id_token": true,

	// Presigned / signed URL formats (always a credential, even when the name
	// alone looks harmless). Combinations such as Expires with Signature or
	// Key-Pair-Id, and Azure SAS (sv, se, sp with sig), are covered by the
	// signature names above; Expires, sv, se or sp alone are not signatures.
	"x-amz-signature": true, "x-amz-credential": true, "x-amz-security-token": true,
	"awsaccesskeyid": true, "key-pair-id": true, "policy": true,
	"googleaccessid": true, "x-goog-signature": true, "x-goog-credential": true,
}

// validSubmitURL is validFeedURL (http or https, no userinfo, no control
// characters, at most 2048 bytes) plus: no query parameter whose name is in
// secretQueryNames, compared case-insensitively after percent-decoding.
func validSubmitURL(s string) bool {
	if !validFeedURL(s) {
		return false
	}
	u, err := url.Parse(s)
	return err == nil && !secretQuery(u.RawQuery)
}

func secretQuery(raw string) bool {
	for _, pair := range strings.FieldsFunc(raw, func(r rune) bool { return r == '&' || r == ';' }) {
		name, _, _ := strings.Cut(pair, "=")
		if dec, err := url.QueryUnescape(name); err == nil {
			name = dec
		}
		if secretQueryNames[strings.ToLower(name)] {
			return true
		}
	}
	return false
}

// privatePathWords are whole words that, in a feed URL's path, mark a feed
// made for one listener or one paying audience. The app keeps the same list
// (app/lib/domain/feed_submission.dart).
var privatePathWords = map[string]bool{
	"private": true, "token": true, "secret": true, "auth": true, "premium": true,
	"member": true, "members": true, "subscriber": true, "subscribers": true,
	"patron": true, "patrons": true,
}

// paidFeedHosts are services that host members-only feeds; a feed on one of
// them, or on a subdomain, is private. Same list in the app.
var paidFeedHosts = []string{"supercast.com", "patreon.com", "memberful.com", "supportingcast.fm"}

// privateFeedURL reports whether a feed URL looks like it belongs to one
// listener: credentials, a secret-looking query name, a path word from
// privatePathWords (the path is split on anything but Unicode letters and
// decimal digits, after percent-decoding, case-insensitively), or a host in
// paidFeedHosts. Such a feed is never shared nor submitted to Podcast Index:
// once public, its token is public for good. Long random ids alone do not
// count (many public hosts use them). Callers check it after the URL passed
// validation, so what was refused before T11 (malformed, credentials, secret
// query names) keeps its invalid_request and private_feed is only the new rule.
func privateFeedURL(s string) bool {
	u, err := url.Parse(s)
	if err != nil {
		return false
	}
	if u.User != nil || secretQuery(u.RawQuery) {
		return true
	}
	host := strings.ToLower(strings.TrimSuffix(u.Hostname(), "."))
	for _, d := range paidFeedHosts {
		if host == d || strings.HasSuffix(host, "."+d) {
			return true
		}
	}
	notWord := func(r rune) bool { return !unicode.IsLetter(r) && !unicode.IsDigit(r) }
	for _, w := range strings.FieldsFunc(strings.ToLower(u.Path), notWord) {
		if privatePathWords[w] {
			return true
		}
	}
	return false
}

// refusePrivateFeed answers 400 private_feed when feedURL is private.
func refusePrivateFeed(w http.ResponseWriter, feedURL string) bool {
	if !privateFeedURL(feedURL) {
		return false
	}
	writeError(w, http.StatusBadRequest, "private_feed", "private feeds are never shared or submitted")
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

// userBudget holds one user's rolling-window usage.
type userBudget struct {
	user    string
	adds    []time.Time // reservations that reached (or are in) Podcast Index add
	lookups []time.Time // upstream lookups made on the user's behalf
	last    time.Time   // last time the entry was used; the table is ordered by it
}

type budgetResult int

const (
	budgetOK      budgetResult = iota
	budgetLimited              // the user's allowance is used up (429)
	budgetFull                 // the user table is full of active users (503)
)

// outcome kinds of one shared submission.
type outcomeKind int

const (
	outOK      outcomeKind = iota // answered with status
	outFailed                     // upstream failure: shared with waiting requests
	outLimited                    // the leader's own allowance: waiters retry on their own
	outFull                       // user table full: waiters retry
	outAborted                    // the leader's client left: waiters retry
)

type outcome struct {
	kind   outcomeKind
	status string        // outOK
	retry  time.Duration // outLimited
	op     string        // outFailed
	reason string        // outFailed
}

// flight is one in-flight lookup/add for a feed URL, shared by every request
// for that URL meanwhile.
type flight struct {
	done chan struct{}
	out  outcome
}

// submissions holds the only state of the feature, in memory: a 24 h cache of
// recently answered feed URLs (not tied to any user), the in-flight
// submissions by URL, and per-user rolling budgets of adds and lookups.
// Nothing records which user submitted which URL, and nothing survives a
// restart.
//
// The user table holds at most maxUsers entries, kept in a list ordered by
// last use. When it is full a new user first frees the entries at the front
// that left the window (amortised O(1); never a sweep of the whole table). If
// the oldest entry is still inside the window the new user is rejected with
// 503 rather than evicting an active user, because eviction would hand that
// user a fresh allowance. Known users are never affected.
type submissions struct {
	mu       sync.Mutex
	cache    map[string]submitCacheEntry
	flights  map[string]*flight
	users    map[string]*list.Element // value: *userBudget
	order    list.List                // front = least recently used
	maxUsers int
}

func newSubmissions(maxUsers int) *submissions {
	return &submissions{
		cache:    make(map[string]submitCacheEntry),
		flights:  make(map[string]*flight),
		users:    make(map[string]*list.Element),
		maxUsers: maxUsers,
	}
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

// join returns the in-flight submission for the URL, creating it (leader =
// true) when there is none.
func (s *submissions) join(url string) (f *flight, leader bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if f, ok := s.flights[url]; ok {
		return f, false
	}
	f = &flight{done: make(chan struct{})}
	s.flights[url] = f
	return f, true
}

func (s *submissions) finish(url string, f *flight, out outcome) {
	s.mu.Lock()
	f.out = out
	delete(s.flights, url)
	s.mu.Unlock()
	close(f.done)
}

func prune(ts []time.Time, now time.Time) []time.Time {
	keep := ts[:0]
	for _, t := range ts {
		if now.Sub(t) < submitWindow {
			keep = append(keep, t)
		}
	}
	return keep
}

// budget returns the user's entry, pruned to the window and marked as used
// now. With create it adds one for a new user, or returns nil when the table
// is full; without create it returns nil for an unknown user. Caller holds mu.
func (s *submissions) budget(user string, now time.Time, create bool) *userBudget {
	if el, ok := s.users[user]; ok {
		b := el.Value.(*userBudget)
		b.adds, b.lookups = prune(b.adds, now), prune(b.lookups, now)
		if create {
			b.last = now
			s.order.MoveToBack(el)
		}
		return b
	}
	if !create {
		return nil
	}
	for len(s.users) >= s.maxUsers {
		front := s.order.Front()
		if front == nil || now.Sub(front.Value.(*userBudget).last) < submitWindow {
			return nil
		}
		delete(s.users, front.Value.(*userBudget).user)
		s.order.Remove(front)
	}
	b := &userBudget{user: user, last: now}
	s.users[user] = s.order.PushBack(b)
	return b
}

func (s *submissions) userCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.users)
}

// hasAllowance reports, without reserving, whether the user can still make an
// add; otherwise the time until the oldest one leaves the window.
func (s *submissions) hasAllowance(user string, now time.Time) (bool, time.Duration) {
	s.mu.Lock()
	defer s.mu.Unlock()
	b := s.budget(user, now, false)
	if b == nil || len(b.adds) < submitPerUserPerDay {
		return true, 0
	}
	return false, b.adds[0].Add(submitWindow).Sub(now)
}

// takeLookup records one upstream lookup for the user unless the rolling
// daily lookup budget is used up (budgetLimited, with the time to wait) or a
// new user cannot be admitted to a full table (budgetFull).
func (s *submissions) takeLookup(user string, now time.Time) (budgetResult, time.Duration) {
	s.mu.Lock()
	defer s.mu.Unlock()
	b := s.budget(user, now, true)
	if b == nil {
		return budgetFull, 0
	}
	if len(b.lookups) >= lookupPerUserPerDay {
		return budgetLimited, b.lookups[0].Add(submitWindow).Sub(now)
	}
	b.lookups = append(b.lookups, now)
	return budgetOK, 0
}

// reserveAdd records one add for the user when fewer than the daily maximum
// fall in the rolling window; otherwise it reports the time left until the
// oldest one leaves the window.
func (s *submissions) reserveAdd(user string, now time.Time) (budgetResult, time.Duration) {
	s.mu.Lock()
	defer s.mu.Unlock()
	b := s.budget(user, now, true)
	if b == nil {
		return budgetFull, 0
	}
	if len(b.adds) >= submitPerUserPerDay {
		return budgetLimited, b.adds[0].Add(submitWindow).Sub(now)
	}
	b.adds = append(b.adds, now)
	return budgetOK, 0
}

// refundAdd releases the reservation made at the given time.
func (s *submissions) refundAdd(user string, at time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	el, ok := s.users[user]
	if !ok {
		return
	}
	b := el.Value.(*userBudget)
	for i, t := range b.adds {
		if t.Equal(at) {
			b.adds = append(b.adds[:i], b.adds[i+1:]...)
			return
		}
	}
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
	if refusePrivateFeed(w, body.FeedURL) {
		return
	}
	sub := a.cfg.submitter
	if sub == nil {
		writeError(w, http.StatusServiceUnavailable, "submission_unavailable", "submission is not configured on this server")
		return
	}
	now := a.cfg.now
	a.cfg.stats.Submission(errsummary.Submitted)
	var out outcome
	for {
		if status, ok := a.subs.cached(body.FeedURL, now()); ok {
			writeJSON(w, http.StatusOK, submitResponse{Status: status})
			return
		}
		f, leader := a.subs.join(body.FeedURL)
		if leader {
			out = a.leadSubmission(r.Context(), sub, f, sess.UserID, body.FeedURL)
			break
		}
		select {
		case <-f.done:
		case <-r.Context().Done():
			return
		}
		// The leader's own allowance, a full table or a vanished client say
		// nothing about this request: start over (it may lead next time).
		if k := f.out.kind; k == outOK || k == outFailed {
			out = f.out
			break
		}
	}
	switch out.kind {
	case outOK:
		writeJSON(w, http.StatusOK, submitResponse{Status: out.status})
	case outLimited:
		a.cfg.stats.Submission(errsummary.Refused)
		writeRetry(w, out.retry)
	case outAborted:
		// the client is gone: nothing to write
	default: // outFailed, outFull
		a.cfg.stats.Submission(errsummary.Refused)
		// 503, not 502: Cloudflare replaces 502 bodies.
		writeError(w, http.StatusServiceUnavailable, "submission_unavailable", "podcast submission failed")
	}
}

// leadSubmission performs the submission for the URL on behalf of the user
// and publishes the outcome to the requests waiting on f. Only the lead
// consumes the user's lookup budget and add allowance.
func (a *accounts) leadSubmission(ctx context.Context, sub Submitter, f *flight, user, feedURL string) (out outcome) {
	out = outcome{kind: outAborted}
	defer func() { a.subs.finish(feedURL, f, out) }() // also on panic: waiters retry
	now := a.cfg.now

	// Only the failure category is logged: error text can embed the feed URL
	// (which can be private) or addresses.
	failed := func(op string, err error) outcome {
		if ctx.Err() != nil {
			return outcome{kind: outAborted}
		}
		a.cfg.logger.Warn("podcast submission upstream failed", "op", op, "reason", podcastindex.FailureCategory(err))
		return outcome{kind: outFailed, op: op}
	}
	// Allowance first: a user who could not add anyway costs no lookup.
	if ok, retry := a.subs.hasAllowance(user, now()); !ok {
		return outcome{kind: outLimited, retry: retry}
	}
	switch res, retry := a.subs.takeLookup(user, now()); res {
	case budgetLimited:
		return outcome{kind: outLimited, retry: retry}
	case budgetFull:
		a.cfg.logger.Warn("podcast submission user table full")
		return outcome{kind: outFull}
	}
	known, err := sub.FeedKnown(ctx, feedURL)
	if err != nil {
		return failed("lookup", err)
	}
	if known {
		a.subs.remember(feedURL, "known", now())
		return outcome{kind: outOK, status: "known"}
	}
	at := now()
	switch res, retry := a.subs.reserveAdd(user, at); res {
	case budgetLimited:
		return outcome{kind: outLimited, retry: retry}
	case budgetFull:
		return outcome{kind: outFull}
	}
	if err := sub.AddFeed(ctx, feedURL); err != nil {
		a.subs.refundAdd(user, at) // nothing was submitted: the attempt is free
		return failed("add", err)
	}
	a.subs.remember(feedURL, "submitted", now())
	a.cfg.stats.Submission(errsummary.Added)
	return outcome{kind: outOK, status: "submitted"}
}
