package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store/storetest"
)

func statusOn(h http.Handler, host, path string) int {
	r := httptest.NewRequest(http.MethodGet, path, nil)
	r.Host = host
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, r)
	return rec.Code
}

func TestBackofficeIsOffUnlessFullyConfigured(t *testing.T) {
	api := newHandler(func(string) string { return "" })
	inv := &httpapi.AnnouncementsInvalidator{}
	full := map[string]string{
		"BLACKHOLECAST_ADMIN_HOST":        "admin.example.com",
		"BLACKHOLECAST_ADMIN_TEAM_DOMAIN": "https://team.cloudflareaccess.com",
		"BLACKHOLECAST_ADMIN_AUD":         "aud",
	}
	for name, env := range map[string]map[string]string{
		"nothing set": {},
		"no AUD":      {"BLACKHOLECAST_ADMIN_HOST": full["BLACKHOLECAST_ADMIN_HOST"], "BLACKHOLECAST_ADMIN_TEAM_DOMAIN": full["BLACKHOLECAST_ADMIN_TEAM_DOMAIN"]},
	} {
		h := withBackoffice(func(k string) string { return env[k] }, api, storetest.NewFake(), inv, nil, &httpapi.MinBuildInvalidator{}, nil, nil)
		if got := statusOn(h, "admin.example.com", "/"); got != http.StatusNotFound {
			t.Errorf("%s: GET / on the admin host = %d, want 404", name, got)
		}
	}
	// Configured, but without a database: still off.
	h := withBackoffice(func(k string) string { return full[k] }, api, nil, inv, nil, &httpapi.MinBuildInvalidator{}, nil, nil)
	if got := statusOn(h, "admin.example.com", "/"); got != http.StatusNotFound {
		t.Errorf("no store: %d, want 404", got)
	}
}

func TestBackofficeOwnsItsHostAndNothingElse(t *testing.T) {
	env := map[string]string{
		"BLACKHOLECAST_ADMIN_HOST":        "admin.example.com",
		"BLACKHOLECAST_ADMIN_TEAM_DOMAIN": "https://team.cloudflareaccess.com",
		"BLACKHOLECAST_ADMIN_AUD":         "aud",
	}
	api := newHandler(func(string) string { return "" })
	h := withBackoffice(func(k string) string { return env[k] }, api, storetest.NewFake(), &httpapi.AnnouncementsInvalidator{}, nil, &httpapi.MinBuildInvalidator{}, nil, nil)
	if got := statusOn(h, "admin.example.com", "/"); got != http.StatusForbidden {
		t.Errorf("admin host without a token = %d, want 403", got)
	}
	if got := statusOn(h, "admin.example.com", "/health"); got != http.StatusForbidden {
		t.Errorf("/health on the admin host = %d, want 403 (the API is not served there)", got)
	}
	if got := statusOn(h, "api.example.com", "/health"); got != http.StatusOK {
		t.Errorf("/health on the API host = %d, want 200", got)
	}
	if got := statusOn(h, "api.example.com", "/announcements/new"); got != http.StatusNotFound {
		t.Errorf("a backoffice path on the API host = %d, want 404", got)
	}
}

// The API handler the server builds refuses a build below the minimum the
// store holds, and never /health; the backoffice host has the minimum build
// page behind Access like its other pages.
func TestMinimumBuildIsWiredIntoTheServer(t *testing.T) {
	fake := storetest.NewFake()
	ctx := context.Background()
	if err := fake.RaiseHighestBuild(ctx, "ios", 30, time.Now()); err != nil {
		t.Fatal(err)
	}
	if err := fake.SetMinBuild(ctx, "ios", 20, time.Now()); err != nil {
		t.Fatal(err)
	}
	api := newHandler(func(string) string { return "" }, httpapi.WithMinBuild(fake))
	get := func(path string) int {
		r := httptest.NewRequest(http.MethodGet, path, nil)
		r.Header.Set("X-App-Platform", "ios")
		r.Header.Set("X-App-Build", "19")
		rec := httptest.NewRecorder()
		api.ServeHTTP(rec, r)
		return rec.Code
	}
	if got := get("/v1/announcements"); got != http.StatusUpgradeRequired {
		t.Errorf("build 19 on /v1 = %d, want 426", got)
	}
	if got := get("/health"); got != http.StatusOK {
		t.Errorf("/health = %d, want 200", got)
	}
	env := map[string]string{
		"BLACKHOLECAST_ADMIN_HOST":        "admin.example.com",
		"BLACKHOLECAST_ADMIN_TEAM_DOMAIN": "https://team.cloudflareaccess.com",
		"BLACKHOLECAST_ADMIN_AUD":         "aud",
	}
	h := withBackoffice(func(k string) string { return env[k] }, api, fake, &httpapi.AnnouncementsInvalidator{}, fake, &httpapi.MinBuildInvalidator{}, nil, nil)
	if got := statusOn(h, "admin.example.com", "/min-build"); got != http.StatusForbidden {
		t.Errorf("/min-build on the admin host without a token = %d, want 403", got)
	}
}
