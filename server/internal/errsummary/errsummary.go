// Package errsummary keeps in-memory counts of what went wrong in the server
// (HTTP error statuses per route group, mail send failures, store errors,
// app-token rejections) and emails a daily summary. Only fixed categories are
// counted: never an address, token, IP, URL, id or code.
package errsummary

import (
	"net/http"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"
)

// groups are the route groups, in report order. "other" is everything else.
var groups = []string{"sync", "auth", "search", "discover", "transcripts", "other"}

// notable are the status codes counted on their own besides their class.
var notable = map[int]bool{401: true, 413: true, 429: true, 500: true, 502: true, 503: true}

// group names the route group of a request path. The path is cleaned the way
// ServeMux does, and only whole segments match, so nothing else of the path is
// ever kept.
func group(p string) string {
	p = path.Clean("/" + p)
	for _, g := range []struct{ prefix, name string }{
		{"/v1/sync", "sync"},
		{"/v1/auth", "auth"},
		{"/v1/search", "search"},
		{"/v1/discover", "discover"},
		{"/v1/transcripts", "transcripts"},
	} {
		if p == g.prefix || strings.HasPrefix(p, g.prefix+"/") {
			return g.name
		}
	}
	return "other"
}

// Counters is safe for concurrent use. Methods that record are no-ops on a nil
// *Counters, so callers need no check when the summary is disabled.
type Counters struct {
	now func() time.Time

	mu       sync.Mutex
	since    time.Time
	requests int
	status   map[string]map[string]int
	mail     map[string]int
	store    map[string]int
	rejected int
	shares   int
	refused  int // share links refused by the daily cap

	// login code requests: mails the provider accepted, and refusals by the
	// per-address limits and by the global daily cap
	loginSent, loginRefusedAddress, loginRefusedGlobal int

	// tokenCount is how many app tokens the server accepts (set once, kept
	// across windows); tokenUse counts accepted requests per 1-based position.
	tokenCount int
	tokenUse   map[int]int

	newAccounts, deletedAccounts, syncRequests int
	usage                                      map[string]int
	submissions                                map[string]int
	latency                                    map[string]*Histogram
	routes                                     map[string]int
}

// maxRouteKeys bounds the distinct routes kept per window.
const maxRouteKeys = 50

// New returns counters whose window starts now.
func New(now func() time.Time) *Counters {
	c := &Counters{now: now}
	c.reset()
	return c
}

// reset starts a new window; c.mu must be held (or c not yet shared).
func (c *Counters) reset() {
	c.since = c.now()
	c.requests = 0
	c.status = map[string]map[string]int{}
	c.mail = map[string]int{}
	c.store = map[string]int{}
	c.rejected = 0
	c.shares = 0
	c.refused = 0
	c.loginSent, c.loginRefusedAddress, c.loginRefusedGlobal = 0, 0, 0
	c.tokenUse = map[int]int{}
	c.newAccounts, c.deletedAccounts, c.syncRequests = 0, 0, 0
	c.usage = map[string]int{}
	c.submissions = map[string]int{}
	c.latency = map[string]*Histogram{}
	c.routes = map[string]int{}
}

// MailFailure counts a failed mail send by its fixed category.
func (c *Counters) MailFailure(kind string) {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.mail[kind]++
	c.mu.Unlock()
}

// StoreError counts a store or internal error by its operation name.
func (c *Counters) StoreError(op string) {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.store[op]++
	c.mu.Unlock()
}

// TokenRejected counts a request refused for its app token.
func (c *Counters) TokenRejected() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.rejected++
	c.mu.Unlock()
}

// SetAppTokenCount records how many app tokens the server accepts. The count
// is configuration, so it is not reset with the window.
func (c *Counters) SetAppTokenCount(n int) {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.tokenCount = n
	c.mu.Unlock()
}

// AppTokenAccepted counts a request accepted with the app token at position
// pos (1-based, the order of the configured list). The value is never seen.
func (c *Counters) AppTokenAccepted(pos int) {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.tokenUse[pos]++
	c.mu.Unlock()
}

// ShareCreated counts a share link created for a new item (not a repeat).
func (c *Counters) ShareCreated() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.shares++
	c.mu.Unlock()
}

// ShareRefused counts a share link creation refused by the global daily cap.
func (c *Counters) ShareRefused() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.refused++
	c.mu.Unlock()
}

// LoginCodeSent counts a login code email the provider accepted.
func (c *Counters) LoginCodeSent() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.loginSent++
	c.mu.Unlock()
}

// LoginCodeRefusedByAddress counts a login code request refused by a
// per-address limit (hourly or daily).
func (c *Counters) LoginCodeRefusedByAddress() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.loginRefusedAddress++
	c.mu.Unlock()
}

// LoginCodeRefusedByCap counts a login code request refused by the global
// daily cap on login emails.
func (c *Counters) LoginCodeRefusedByCap() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.loginRefusedGlobal++
	c.mu.Unlock()
}

// AccountCreated counts an account created by a first sign in.
func (c *Counters) AccountCreated() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.newAccounts++
	c.mu.Unlock()
}

// AccountDeleted counts an account deleted by its owner.
func (c *Counters) AccountDeleted() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.deletedAccounts++
	c.mu.Unlock()
}

// Submission counts a podcast submission outcome (Submitted, Added or
// Refused); any other value is ignored.
func (c *Counters) Submission(kind string) {
	if c == nil {
		return
	}
	for _, k := range submissionKinds {
		if k == kind {
			c.mu.Lock()
			c.submissions[kind]++
			c.mu.Unlock()
			return
		}
	}
}

// addRoute counts a 5xx or 429 under the route template that served it (the
// mux pattern, never the path), so no id or query is kept; c.mu must be held.
func (c *Counters) addRoute(code int, pattern string) {
	if pattern == "" {
		pattern = "(no route)"
	}
	c.addRouteKey(strconv.Itoa(code)+" "+pattern, 1)
}

// addRouteKey adds n to a "<code> <pattern>" key. Past maxRouteKeys distinct
// keys the count goes to one bucket per class ("5xx (other routes)" or
// "429 (other routes)"), which are kept apart so the total never passes the
// cap; c.mu must be held.
func (c *Counters) addRouteKey(key string, n int) {
	if _, ok := c.routes[key]; !ok && len(c.routes) >= maxRouteKeys-2 && !strings.HasSuffix(key, otherRoutes) {
		if strings.HasPrefix(key, "429 ") {
			key = "429 " + otherRoutes
		} else {
			key = "5xx " + otherRoutes
		}
	}
	c.routes[key] += n
}

const otherRoutes = "(other routes)"

// observe records one response time in an endpoint group; c.mu must be held.
func (c *Counters) observe(group string, d time.Duration) {
	h := c.latency[group]
	if h == nil {
		h = &Histogram{}
		c.latency[group] = h
	}
	h.observe(d)
}

// record counts one request. latencyGroup "" means the group of the path.
func (c *Counters) record(p, pattern string, code int, took time.Duration, latencyGroup string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.requests++
	if latencyGroup == "" {
		latencyGroup = latencyGroupOf(p)
		if k := usageOf(pattern); k != "" {
			c.usage[k]++
		}
		if strings.HasSuffix(pattern, " /v1/sync") || pattern == "/v1/sync" {
			c.syncRequests++
		}
	}
	c.observe(latencyGroup, took)
	if code >= 500 || code == http.StatusTooManyRequests {
		c.addRoute(code, pattern)
	}
	if code < 400 {
		return
	}
	g := group(p)
	m := c.status[g]
	if m == nil {
		m = map[string]int{}
		c.status[g] = m
	}
	m[strconv.Itoa(code/100)+"xx"]++
	if notable[code] {
		m[strconv.Itoa(code)]++
	}
}

// Wrap counts every request, its response status and its response time around
// next.
func (c *Counters) Wrap(next http.Handler) http.Handler { return c.wrap(next, "") }

// WrapShareHost is Wrap for the share link host: its requests are timed in
// the "shares" group, whatever their path.
func (c *Counters) WrapShareHost(next http.Handler) http.Handler { return c.wrap(next, "shares") }

func (c *Counters) wrap(next http.Handler, latencyGroup string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := c.now()
		sw := &statusWriter{ResponseWriter: w, code: http.StatusOK}
		defer func() {
			p := recover()
			if p != nil && !sw.written {
				sw.code = http.StatusInternalServerError // net/http will drop the connection
			}
			c.record(r.URL.Path, r.Pattern, sw.code, c.now().Sub(start), latencyGroup)
			if p != nil {
				panic(p)
			}
		}()
		next.ServeHTTP(sw, r)
	})
}

// statusWriter remembers the first status written.
type statusWriter struct {
	http.ResponseWriter
	code    int
	written bool
}

func (w *statusWriter) WriteHeader(code int) {
	if !w.written && code >= 200 {
		w.code, w.written = code, true
	}
	w.ResponseWriter.WriteHeader(code)
}

func (w *statusWriter) Write(b []byte) (int, error) {
	w.written = true // an implicit 200 when WriteHeader was not called
	return w.ResponseWriter.Write(b)
}

// Unwrap lets http.ResponseController reach Flush and the like.
func (w *statusWriter) Unwrap() http.ResponseWriter { return w.ResponseWriter }

// Snapshot is the counts of one window. Status maps a route group to "4xx",
// "5xx" and the notable codes ("401", "429", ...); the class counts include
// the notable ones.
type Snapshot struct {
	Since           time.Time
	Requests        int
	Status          map[string]map[string]int
	MailFailures    map[string]int
	StoreErrors     map[string]int
	TokenRejections int
	// AppTokenCount is the number of configured app tokens; AppTokenUse the
	// accepted requests per 1-based token position.
	AppTokenCount int
	AppTokenUse   map[int]int
	// SharesCreated is the share links created for new items in the window.
	SharesCreated int
	// SharesRefused is the creations the global daily cap refused.
	SharesRefused int
	// LoginCodesSent is the login code emails the provider accepted;
	// LoginCodesRefusedAddress and LoginCodesRefusedGlobal the requests the
	// per-address limits and the global daily cap refused.
	LoginCodesSent, LoginCodesRefusedAddress, LoginCodesRefusedGlobal int
	// ShowLoginMail asks Format for the login code lines (accounts are on).
	ShowLoginMail bool

	// The overview counts of the window: accounts created and deleted, sync
	// requests, requests per counted group (Usage, keys as usageKeys),
	// podcast submissions (keys Submitted, Added, Refused) and response times
	// per endpoint group.
	NewAccounts, DeletedAccounts, SyncRequests int
	Usage                                      map[string]int
	Submissions                                map[string]int
	Latency                                    map[string]Histogram
	// Routes counts the 5xx and 429 responses per "<code> <route template>".
	Routes map[string]int

	// Read from the store by the Reporter at send time (the zero value means
	// unavailable): distinct accounts with a session used in the window, the
	// database size in bytes, and the share links created in the window.
	Active, DBSize Reading
	// ServerName is set by the Reporter; empty leaves it out of the title.
	ServerName string
	Shared     []SharedItem
	SharedOK   bool
	// ShowShares asks Format for the share link lines; SharesTotal is the
	// number of stored share links, -1 when it could not be read. Both are
	// filled by the Reporter, not by the counters.
	ShowShares  bool
	SharesTotal int
}

// SnapshotAndReset returns the counts so far and starts a new window.
func (c *Counters) SnapshotAndReset() Snapshot {
	c.mu.Lock()
	defer c.mu.Unlock()
	lat := make(map[string]Histogram, len(c.latency))
	for g, h := range c.latency {
		lat[g] = *h
	}
	s := Snapshot{Since: c.since, Requests: c.requests, Status: c.status,
		MailFailures: c.mail, StoreErrors: c.store, TokenRejections: c.rejected, SharesCreated: c.shares, SharesRefused: c.refused,
		LoginCodesSent: c.loginSent, LoginCodesRefusedAddress: c.loginRefusedAddress, LoginCodesRefusedGlobal: c.loginRefusedGlobal,
		AppTokenCount: c.tokenCount, AppTokenUse: c.tokenUse,
		NewAccounts: c.newAccounts, DeletedAccounts: c.deletedAccounts, SyncRequests: c.syncRequests,
		Usage: c.usage, Submissions: c.submissions, Latency: lat, Routes: c.routes}
	c.reset()
	return s
}

// Errors counts the events that trigger a report and give its subject number:
// 5xx and 429 responses, mail send failures, store errors and app-token
// rejections. Plain 4xx (404 scanners, 400s) are not triggers. A store error
// is also a 500 and a throttled rejection also a 429, so those count twice.
func (s Snapshot) Errors() int {
	n := s.TokenRejections
	for _, m := range s.Status {
		n += m["5xx"] + m["429"]
	}
	for _, v := range s.MailFailures {
		n += v
	}
	for _, v := range s.StoreErrors {
		n += v
	}
	return n
}

// Failed reports whether the window holds a trigger (see Errors).
func (s Snapshot) Failed() bool { return s.Errors() > 0 }

// Merge adds a snapshot back into the live counters (a report that could not be
// sent); the window then starts at the earlier of the two.
func (c *Counters) Merge(s Snapshot) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if s.Since.Before(c.since) {
		c.since = s.Since
	}
	c.requests += s.Requests
	for g, m := range s.Status {
		if c.status[g] == nil {
			c.status[g] = map[string]int{}
		}
		for k, v := range m {
			c.status[g][k] += v
		}
	}
	for k, v := range s.MailFailures {
		c.mail[k] += v
	}
	for k, v := range s.StoreErrors {
		c.store[k] += v
	}
	c.rejected += s.TokenRejections
	for k, v := range s.AppTokenUse {
		c.tokenUse[k] += v
	}
	c.tokenCount = max(c.tokenCount, s.AppTokenCount)
	c.shares += s.SharesCreated
	c.refused += s.SharesRefused
	c.loginSent += s.LoginCodesSent
	c.loginRefusedAddress += s.LoginCodesRefusedAddress
	c.loginRefusedGlobal += s.LoginCodesRefusedGlobal
	c.newAccounts += s.NewAccounts
	c.deletedAccounts += s.DeletedAccounts
	c.syncRequests += s.SyncRequests
	for k, v := range s.Usage {
		c.usage[k] += v
	}
	for k, v := range s.Submissions {
		c.submissions[k] += v
	}
	for k, v := range s.Routes {
		c.addRouteKey(k, v)
	}
	for g, h := range s.Latency {
		if c.latency[g] == nil {
			c.latency[g] = &Histogram{}
		}
		c.latency[g].add(h)
	}
}
