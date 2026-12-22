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

// WithAppToken requires header X-App-Token equal to one of the tokens in value
// on every /v1/* request (401 unauthorized otherwise). value is one token or a
// comma-separated list (see AppTokens), so a rotation can accept the new and
// the old token at once. /health stays open. A value with no token disables
// the check (local development). A token is never logged.
func WithAppToken(value string) Option { return func(c *config) { c.appTokens = AppTokens(value) } }

// AppTokens splits a comma-separated list of app tokens: ASCII spaces and
// tabs around an entry are trimmed (any other character, a no-break space
// included, is part of the token, as before lists existed) and empty entries
// dropped, so a value with no token gives nil. The order is
// kept: it is the position the daily report counts by. A token cannot
// contain a comma.
func AppTokens(value string) []string {
	var out []string
	for _, e := range strings.Split(value, ",") {
		if e = strings.Trim(e, " \t"); e != "" {
			out = append(out, e)
		}
	}
	return out
}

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
	if len(cfg.appTokens) == 0 {
		return next
	}
	wants := make([][sha256.Size]byte, len(cfg.appTokens))
	for i, t := range cfg.appTokens {
		wants[i] = sha256.Sum256([]byte(t))
	}
	cfg.stats.SetAppTokenCount(len(wants))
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
		// Compare against every configured token, with no early exit, so the
		// work does not depend on which entry matched (or whether one did).
		// pos is the 1-based position of the first match, 0 for none.
		pos, found := 0, 0
		for i := range wants {
			eq := subtle.ConstantTimeCompare(got[:], wants[i][:])
			pos = subtle.ConstantTimeSelect(eq&(1^found), i+1, pos)
			found |= eq
		}
		if len(values) == 1 && found == 1 {
			cfg.stats.AppTokenAccepted(pos)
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
