package httpapi

import (
	"crypto/sha256"
	"crypto/subtle"
	"net/http"
	"path"
	"strconv"
	"strings"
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
	failures := newRateLimiter(cfg.rateLimit, cfg.rateWindow, cfg.now)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !underV1(r.URL.Path) {
			next.ServeHTTP(w, r)
			return
		}
		// Hash both sides so the compare is constant-time and independent of
		// the supplied token's length. Exactly one header value is accepted.
		var supplied string
		values := r.Header.Values(appTokenHeader)
		if len(values) == 1 {
			supplied = values[0]
		}
		got := sha256.Sum256([]byte(supplied))
		if len(values) == 1 && subtle.ConstantTimeCompare(got[:], want[:]) == 1 {
			next.ServeHTTP(w, r)
			return
		}
		if ok, retry := failures.allow(clientIP(r, cfg.trustCFIP)); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry/time.Second)+1))
			writeError(w, http.StatusTooManyRequests, "rate_limited", "too many requests")
			return
		}
		// Fixed message, no token, query or path: makes an app token that
		// does not match the builds visible. Bounded by the limiter above.
		cfg.logger.Warn("app token rejected")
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
