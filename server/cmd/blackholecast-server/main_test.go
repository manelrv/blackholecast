package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func status(h http.Handler, path string) int {
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
	return rec.Code
}

func TestSearchDisabledWithoutBothCredentials(t *testing.T) {
	cases := map[string]map[string]string{
		"none":        {},
		"key only":    {"PODCASTINDEX_API_KEY": "fake-key"},
		"secret only": {"PODCASTINDEX_API_SECRET": "fake-secret"},
	}
	for name, env := range cases {
		t.Run(name, func(t *testing.T) {
			h := newHandler(func(k string) string { return env[k] })
			if got := status(h, "/v1/search/podcasts?q=x"); got != http.StatusServiceUnavailable {
				t.Errorf("search status = %d, want 503", got)
			}
			if got := status(h, "/health"); got != http.StatusOK {
				t.Errorf("health status = %d, want 200", got)
			}
		})
	}
}

func TestSearchEnabledWithBothCredentials(t *testing.T) {
	env := map[string]string{"PODCASTINDEX_API_KEY": "fake-key", "PODCASTINDEX_API_SECRET": "fake-secret"}
	h := newHandler(func(k string) string { return env[k] })
	// Invalid query is rejected with 400 (not 503), proving search is wired; no network is used.
	if got := status(h, "/v1/search/podcasts?q="); got != http.StatusBadRequest {
		t.Errorf("status = %d, want 400", got)
	}
}
