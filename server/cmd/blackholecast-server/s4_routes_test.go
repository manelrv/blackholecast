package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestS4TokenRouteContract(t *testing.T) {
	for _, tc := range []struct {
		name, method, path, configured, header string
		status                                 int
		body                                   string
	}{
		{"local_get", "GET", "/v1/search/podcasts?q=x", "", "", 503, ""},
		{"open_health_get", "GET", "/health", "fake", "", 200, "{\"status\":\"ok\"}\n"},
		{"open_health_head", "HEAD", "/health", "fake", "", 200, ""},
		{"search_head", "HEAD", "/v1/search/podcasts?q=x", "fake", "", 401, ""},
		{"search_post", "POST", "/v1/search/podcasts", "fake", "", 401, "{\"error\":{\"code\":\"unauthorized\",\"message\":\"missing or invalid app token\"}}\n"},
		{"unknown_options", "OPTIONS", "/v1/unknown", "fake", "", 401, ""},
		{"trailing_slash", "GET", "/v1/search/podcasts/", "fake", "", 401, ""},
		{"authenticated_post", "POST", "/v1/search/podcasts", "fake", "fake", 405, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			s := httptest.NewServer(newHandler(func(key string) string {
				if key == "BLACKHOLECAST_APP_TOKEN" {
					return tc.configured
				}
				return ""
			}))
			defer s.Close()
			req, err := http.NewRequest(tc.method, s.URL+tc.path, nil)
			if err != nil {
				t.Fatal(err)
			}
			if tc.header != "" {
				req.Header.Set("X-App-Token", tc.header)
			}
			resp, err := s.Client().Do(req)
			if err != nil {
				t.Fatal(err)
			}
			defer resp.Body.Close()
			body, err := io.ReadAll(resp.Body)
			if err != nil {
				t.Fatal(err)
			}
			if resp.StatusCode != tc.status {
				t.Fatalf("status = %d, want %d", resp.StatusCode, tc.status)
			}
			if (tc.body != "" || tc.method == "HEAD") && string(body) != tc.body {
				t.Fatalf("body = %q, want %q", body, tc.body)
			}
		})
	}
}
