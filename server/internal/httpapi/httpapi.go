// Package httpapi exposes the sync server's HTTP API.
// The contract lives in server/api/openapi.yaml; keep both in step.
package httpapi

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"time"
)

// newConfig applies opts over the defaults.
func newConfig(opts []Option) config {
	cfg := config{
		logger:        slog.Default(),
		now:           time.Now,
		cacheSize:     defaultCacheSize,
		rateLimit:     defaultRateLimit,
		rejectedLimit: defaultRejectedLimit,
		rateWindow:    defaultRateWindow,

		transcripts: DefaultTranscriptLimits(),
		cleanupTime: defaultBlobCleanupTimeout,

		codePerEmail: defaultCodePerEmail,
		codePerIP:    defaultCodePerIP,
		codeRateWin:  defaultCodeRateWindow,

		shareLimits: DefaultShareLimits(),
	}
	for _, o := range opts {
		o(&cfg)
	}
	return cfg
}

// NewHandler returns the root HTTP handler with every API route registered.
func NewHandler(opts ...Option) http.Handler {
	cfg := newConfig(opts)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", handleHealth)
	mux.HandleFunc("GET /v1/search/podcasts", newSearchHandler(cfg).serve)
	registerDiscoverRoutes(mux, cfg)
	registerRadioRoutes(mux, cfg)
	registerAnnouncementRoutes(mux, cfg)
	registerAccountRoutes(mux, cfg)
	registerShareRoutes(mux, cfg)
	h := requireToken(cfg, mux)
	if cfg.stats != nil {
		h = cfg.stats.Wrap(h)
	}
	return h
}

type healthResponse struct {
	Status string `json:"status"`
}

func handleHealth(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, healthResponse{Status: "ok"})
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}
