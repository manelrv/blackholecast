package main

import (
	"net/http/httptest"
	"testing"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store/storetest"
)

func TestVerifierT2HostVariantsAndInvalidConfig(t *testing.T) {
	api := newHandler(func(string) string { return "" })
	for _, tc := range []struct {
		name, team, aud, host, forwarded, path, body string
		code                                         int
	}{
		{"actual API host", "https://team.cloudflareaccess.com", "aud", "api.example.com", "admin.example.com", "/announcements/new", "404 page not found\n", 404},
		{"canonical admin host", "https://team.cloudflareaccess.com", "aud", "admin.example.com", "api.example.com", "/health", "Forbidden\n", 403},
		{"normalized admin host", "https://team.cloudflareaccess.com", "aud", "ADMIN.EXAMPLE.COM.:443", "api.example.com", "/announcements/new", "Forbidden\n", 403},
		{"missing AUD", "https://team.cloudflareaccess.com", "", "admin.example.com", "", "/announcements/new", "404 page not found\n", 404},
		{"invalid team domain", "http://team.cloudflareaccess.com", "aud", "admin.example.com", "", "/announcements/new", "404 page not found\n", 404},
	} {
		t.Run(tc.name, func(t *testing.T) {
			settings := map[string]string{"BLACKHOLECAST_ADMIN_HOST": "admin.example.com", "BLACKHOLECAST_ADMIN_TEAM_DOMAIN": tc.team, "BLACKHOLECAST_ADMIN_AUD": tc.aud}
			h := withBackoffice(func(k string) string { return settings[k] }, api, storetest.NewFake(), &httpapi.AnnouncementsInvalidator{}, nil, &httpapi.MinBuildInvalidator{}, nil, nil)
			r := httptest.NewRequest("GET", tc.path, nil)
			r.Host = tc.host
			r.Header.Set("X-Forwarded-Host", tc.forwarded)
			w := httptest.NewRecorder()
			h.ServeHTTP(w, r)
			if w.Code != tc.code || w.Body.String() != tc.body {
				t.Errorf("%s%s: %d %q", tc.host, tc.path, w.Code, w.Body)
			}
			p := httptest.NewRequest("GET", "/v1/announcements", nil)
			p.Host = "api.example.com"
			before, after := httptest.NewRecorder(), httptest.NewRecorder()
			api.ServeHTTP(before, p)
			h.ServeHTTP(after, p)
			if after.Code != before.Code || after.Body.String() != before.Body.String() {
				t.Errorf("existing API response changed to %d %q", after.Code, after.Body)
			}
		})
	}
}
