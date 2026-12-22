package httpapi

import (
	"crypto/sha256"
	"crypto/subtle"
	"net/http"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"
)

// appTokenHeader carries the app token on every /v1/* request.
const appTokenHeader = "X-App-Token"

// WithAppToken requires header X-App-Token equal to token on every /v1/*
// request (401 unauthorized otherwise). /health stays open. An empty token
// disables the check (local development). The token is never logged.
func WithAppToken(token string) Option { return func(c *config) { c.appToken = token } }

// WithTrustCFConnectingIP derives the rate-limit client key from the
// CF-Connecting-IP header when it parses as an IP, falling back to the TCP
// peer otherwise. Enable it only when the server is reachable exclusively
// through Cloudflare (e.g. a Cloudflare Tunnel): any other client could send
// the header and pick its own rate-limit key.
func WithTrustCFConnectingIP(trust bool) Option { return func(c *config) { c.trustCFIP = trust } }

// Rejection log cap: at most rejectLogLimit lines per rejectLogWindow across
// all clients, then one summary line for the rest of that window.
const (
	rejectLogLimit  = 10
	rejectLogWindow = time.Minute
)

// rejectLog decides whether an app-token rejection may be logged.
type rejectLog struct {
	mu         sync.Mutex
	now        func() time.Time
	start      time.Time
	lines      int
	summarized bool
}

// next reports whether to log the rejection (log) or the one summary line of
// the window (summary); when both are false the line is dropped.
func (l *rejectLog) next() (log, summary bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if t := l.now(); l.start.IsZero() || t.Sub(l.start) >= rejectLogWindow {
		l.start, l.lines, l.summarized = t, 0, false
	}
	if l.lines < rejectLogLimit {
		l.lines++
		return true, false
	}
	if !l.summarized {
		l.summarized = true
		return false, true
	}
	return false, false
}

// requireToken guards /v1/* with the app token.
//
// Order: the token check runs before the search rate limit. Requests with a
// missing or wrong token never touch the search limiter, so an unauthenticated
// flood cannot drain the budget of legitimate clients. They are still
// throttled, by a separate per-client limiter with the same budget that counts
// only rejected requests (429 rate_limited once exceeded).
func requireToken(cfg config, next http.Handler) http.Handler {
	if cfg.appToken == "" {
		return next
	}
	want := sha256.Sum256([]byte(cfg.appToken))
	failures := newRateLimiter(cfg.rejectedLimit, cfg.rateWindow, cfg.now)
	rejections := &rejectLog{now: cfg.now}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !underV1(r.URL.Path) {
			next.ServeHTTP(w, r)
			return
		}
		// Hash both sides so the compare is constant-time and independent of
		// the supplied token's length. Exactly one header value is accepted.
		var supplied string
		values := r.Header.Values(appTokenHeader)
		reason := "mismatch"
		if len(values) == 0 {
			reason = "missing"
		}
		if len(values) == 1 {
			supplied = values[0]
		}
		got := sha256.Sum256([]byte(supplied))
		if len(values) == 1 && subtle.ConstantTimeCompare(got[:], want[:]) == 1 {
			next.ServeHTTP(w, r)
			return
		}
		cfg.stats.TokenRejected()
		if ok, retry := failures.allow(clientIP(r, cfg.trustCFIP)); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry/time.Second)+1))
			writeError(w, http.StatusTooManyRequests, "rate_limited", "too many requests")
			return
		}
		// Fixed message and reason, no token, query or path: makes an app
		// token that does not match the builds visible. Bounded by the
		// limiter above per client and by rejectLog across clients.
		if log, summary := rejections.next(); log {
			cfg.logger.Warn("app token rejected", "reason", reason)
		} else if summary {
			cfg.logger.Warn("app token rejections suppressed",
				"limit", rejectLogLimit, "window_seconds", int(rejectLogWindow/time.Second))
		}
		writeError(w, http.StatusUnauthorized, "unauthorized", "missing or invalid app token")
	})
}

// underV1 reports whether p, as sent or after the cleaning ServeMux applies
// before routing (path.Clean: dot segments, repeated slashes), is /v1 or
// below it. Checking both forms means a noncanonical path cannot reach /v1
// through a mux redirect without the token.
func underV1(p string) bool {
	return isV1(p) || isV1(path.Clean("/"+p))
}

func isV1(p string) bool { return p == "/v1" || strings.HasPrefix(p, "/v1/") }
