package httpapi

import (
	"context"
	"net/http"
	"sync"
	"time"

	"blackholecast/server/internal/store"
)

const (
	// healthCheckTTL is the shortest time between two pings (from the start
	// of one to the start of the next); the answer is reused in between.
	// /health is open to anyone (no token, no rate limit), so a flood costs
	// the database at most one ping per TTL.
	healthCheckTTL = 5 * time.Second
	// healthPingTimeout stays under the 5 s timeout of the image HEALTHCHECK.
	healthPingTimeout = 2 * time.Second
)

type healthResponse struct {
	Status string `json:"status"`
	// Commit is the running build (main.version: the commit Coolify built, or
	// "dev"); omitted when the handler has no version (tests).
	Commit string `json:"commit,omitempty"`
}

// healthHandler answers /health: 200 {"status":"ok","commit":...} when the
// process is up and, if a database is configured, it answers; 503
// database_unavailable (the error envelope) otherwise.
type healthHandler struct {
	db      store.Pinger // nil: no database (search-only server), liveness only
	now     func() time.Time
	version string

	mu      sync.Mutex // held during the ping, so pings never overlap
	checked time.Time  // when db was last pinged; zero = never
	up      bool
}

func newHealthHandler(cfg config) *healthHandler {
	h := &healthHandler{now: cfg.now, version: cfg.version}
	if p, ok := cfg.store.(store.Pinger); ok {
		h.db = p
	}
	return h
}

func (h *healthHandler) serve(w http.ResponseWriter, r *http.Request) {
	if h.db != nil && !h.databaseUp(r.Context()) {
		writeError(w, http.StatusServiceUnavailable, "database_unavailable", "the database is not answering")
		return
	}
	writeJSON(w, http.StatusOK, healthResponse{Status: "ok", Commit: h.version})
}

func (h *healthHandler) databaseUp(ctx context.Context) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	now := h.now()
	if !h.checked.IsZero() && now.Sub(h.checked) < healthCheckTTL {
		return h.up
	}
	// A client that hangs up must not turn into a "down" answer reused by
	// everyone else.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), healthPingTimeout)
	defer cancel()
	h.up = h.db.Ping(ctx) == nil
	h.checked = now
	return h.up
}
