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
}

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

// ShareCreated counts a share link created for a new item (not a repeat).
func (c *Counters) ShareCreated() {
	if c == nil {
		return
	}
	c.mu.Lock()
	c.shares++
	c.mu.Unlock()
}

func (c *Counters) record(p string, code int) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.requests++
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

// Wrap counts every request and its response status around next.
func (c *Counters) Wrap(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		sw := &statusWriter{ResponseWriter: w, code: http.StatusOK}
		defer func() {
			p := recover()
			if p != nil && !sw.written {
				sw.code = http.StatusInternalServerError // net/http will drop the connection
			}
			c.record(r.URL.Path, sw.code)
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
	// SharesCreated is the share links created for new items in the window.
	// Informational: it never triggers a report.
	SharesCreated int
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
	s := Snapshot{Since: c.since, Requests: c.requests, Status: c.status,
		MailFailures: c.mail, StoreErrors: c.store, TokenRejections: c.rejected, SharesCreated: c.shares}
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
	c.shares += s.SharesCreated
}
