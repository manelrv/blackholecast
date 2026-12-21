package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

const (
	testShareHost = "share.example.test"
	testAPIHost   = "api.example.test"
	testSHA       = "AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB:AB"
)

func shareEnv(extra map[string]string) func(string) string {
	m := map[string]string{
		"BLACKHOLECAST_APP_TOKEN":  "tok",
		"BLACKHOLECAST_SHARE_HOST": testShareHost,
	}
	for k, v := range extra {
		m[k] = v
	}
	return func(k string) string { return m[k] }
}

// shareServer assembles the handler the way run does for the share feature.
func shareServer(getenv func(string) string, st *storetest.Fake) http.Handler {
	host, opts := shareSettings(getenv)
	if st != nil {
		opts = append(opts, httpapi.WithShares(st))
	}
	api := newHandler(getenv, opts...)
	return withShareHost(host, api, newShareHandler(getenv, opts...))
}

func sendHost(h http.Handler, method, host, path, body string, hdr map[string]string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Host = host
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func seededStore(t *testing.T) *storetest.Fake {
	t.Helper()
	f := storetest.NewFake()
	if _, _, err := f.UpsertShare(context.Background(), store.Share{Code: "podabc234", Kind: "podcast", FeedURL: "https://f.example.com/a.xml", Title: "Space Talk"}, time.Now()); err != nil {
		t.Fatal(err)
	}
	return f
}

func TestShareHostIsToldByTheHostHeader(t *testing.T) {
	h := shareServer(shareEnv(nil), seededStore(t))

	page := sendHost(h, "GET", testShareHost, "/podabc234", "", nil)
	if page.Code != 200 || !strings.Contains(page.Body.String(), "Space Talk") {
		t.Fatalf("share host page: %d %s", page.Code, page.Body)
	}
	if rec := sendHost(h, "GET", strings.ToUpper(testShareHost)+".:443", "/podabc234", "", nil); rec.Code != 200 {
		t.Errorf("share host with case, a trailing dot and a port: %d", rec.Code)
	}
	// The API host never serves the pages, whatever a header says.
	for name, hdr := range map[string]map[string]string{"plain": nil, "X-Forwarded-Host": {"X-Forwarded-Host": testShareHost}, "Forwarded": {"Forwarded": "host=" + testShareHost}} {
		rec := sendHost(h, "GET", testAPIHost, "/podabc234", "", hdr)
		if rec.Code != 404 || strings.Contains(rec.Body.String(), "Space Talk") {
			t.Errorf("API host with %s: %d %s", name, rec.Code, rec.Body)
		}
	}
	// The share host never serves the API.
	for _, p := range []string{"/v1/shares/podabc234", "/health", "/v1/discover/trending"} {
		hdr := map[string]string{"X-App-Token": "tok"}
		if rec := sendHost(h, "GET", testShareHost, p, "", hdr); rec.Code != 404 || strings.Contains(rec.Header().Get("Content-Type"), "json") {
			t.Errorf("share host %s: %d %q", p, rec.Code, rec.Header().Get("Content-Type"))
		}
	}
	if rec := sendHost(h, "POST", testShareHost, "/v1/shares", `{}`, map[string]string{"X-App-Token": "tok"}); rec.Code == 201 || rec.Code == 400 {
		t.Errorf("POST /v1/shares on the share host reached the API: %d", rec.Code)
	}
	// The API host still works, and the links it makes name the share host.
	body := `{"kind":"podcast","feedUrl":"https://f.example.com/b.xml","title":"Other"}`
	rec := sendHost(h, "POST", testAPIHost, "/v1/shares", body, map[string]string{"X-App-Token": "tok"})
	if rec.Code != 201 || !strings.Contains(rec.Body.String(), `"url":"https://`+testShareHost+`/`) {
		t.Errorf("API host create: %d %s", rec.Code, rec.Body)
	}
	if rec := sendHost(h, "GET", testAPIHost, "/health", "", nil); rec.Code != 200 {
		t.Errorf("API host health: %d", rec.Code)
	}
}

func TestShareWithoutAHostIsOffAndTheAPIAnswers503(t *testing.T) {
	h := shareServer(shareEnv(map[string]string{"BLACKHOLECAST_SHARE_HOST": ""}), seededStore(t))
	if rec := sendHost(h, "GET", testShareHost, "/podabc234", "", nil); rec.Code != 404 || strings.Contains(rec.Body.String(), "Space Talk") {
		t.Errorf("page: %d", rec.Code)
	}
	rec := sendHost(h, "POST", testAPIHost, "/v1/shares", `{"kind":"podcast","feedUrl":"https://f.example.com/b.xml","title":"T"}`, map[string]string{"X-App-Token": "tok"})
	if rec.Code != 503 || !strings.Contains(rec.Body.String(), "shares_unavailable") {
		t.Errorf("create: %d %s", rec.Code, rec.Body)
	}
}

func TestShareWellKnownFilesComeFromTheEnvironment(t *testing.T) {
	env := shareEnv(map[string]string{
		"BLACKHOLECAST_SHARE_APPLE_TEAM_ID":  "ABCDE12345",
		"BLACKHOLECAST_SHARE_ANDROID_SHA256": testSHA + ", " + strings.ReplaceAll(testSHA, "AB", "cd"),
	})
	h := shareServer(env, seededStore(t))
	aasa := sendHost(h, "GET", testShareHost, "/.well-known/apple-app-site-association", "", nil)
	if aasa.Code != 200 || !strings.Contains(aasa.Body.String(), "ABCDE12345.com.blackholecast.app") {
		t.Errorf("aasa: %d %s", aasa.Code, aasa.Body)
	}
	links := sendHost(h, "GET", testShareHost, "/.well-known/assetlinks.json", "", nil)
	if links.Code != 200 || !strings.Contains(links.Body.String(), `"package_name":"com.blackholecast.app"`) ||
		!strings.Contains(links.Body.String(), testSHA) || !strings.Contains(links.Body.String(), strings.ReplaceAll(testSHA, "AB", "CD")) {
		t.Errorf("assetlinks: %d %s", links.Code, links.Body)
	}

	custom := shareServer(shareEnv(map[string]string{
		"BLACKHOLECAST_SHARE_APPLE_TEAM_ID": "ABCDE12345", "BLACKHOLECAST_SHARE_APPLE_BUNDLE_ID": "com.example.dev",
		"BLACKHOLECAST_SHARE_ANDROID_SHA256": testSHA, "BLACKHOLECAST_SHARE_ANDROID_PACKAGE": "com.example.dev",
	}), seededStore(t))
	if b := sendHost(custom, "GET", testShareHost, "/.well-known/apple-app-site-association", "", nil).Body.String(); !strings.Contains(b, "ABCDE12345.com.example.dev") {
		t.Errorf("custom bundle id: %s", b)
	}
	if b := sendHost(custom, "GET", testShareHost, "/.well-known/assetlinks.json", "", nil).Body.String(); !strings.Contains(b, `"package_name":"com.example.dev"`) {
		t.Errorf("custom package: %s", b)
	}

	none := shareServer(shareEnv(nil), seededStore(t))
	for _, p := range []string{"/.well-known/apple-app-site-association", "/.well-known/assetlinks.json"} {
		if rec := sendHost(none, "GET", testShareHost, p, "", nil); rec.Code != 404 {
			t.Errorf("%s without configuration: %d", p, rec.Code)
		}
	}
}

func TestShareInvalidSettingsAreIgnoredWithAWarningThatNamesTheVariable(t *testing.T) {
	for _, tc := range []struct{ name, variable, value string }{
		{"host with a scheme", "BLACKHOLECAST_SHARE_HOST", "https://zzq-host.example.test"},
		{"host with a port", "BLACKHOLECAST_SHARE_HOST", "zzq-host.example.test:8443"},
		{"bad team id", "BLACKHOLECAST_SHARE_APPLE_TEAM_ID", "zzq-team"},
		{"bad bundle id", "BLACKHOLECAST_SHARE_APPLE_BUNDLE_ID", "Zzq Bundle"},
		{"bad fingerprint", "BLACKHOLECAST_SHARE_ANDROID_SHA256", "zzq-fingerprint"},
		{"bad package", "BLACKHOLECAST_SHARE_ANDROID_PACKAGE", "Zzq Package"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			logs := captureLogs(t)
			env := map[string]string{
				"BLACKHOLECAST_SHARE_APPLE_TEAM_ID": "ABCDE12345", "BLACKHOLECAST_SHARE_ANDROID_SHA256": testSHA,
				tc.variable: tc.value,
			}
			h := shareServer(shareEnv(env), seededStore(t))
			out := logs.String()
			if !strings.Contains(out, tc.variable) || strings.Contains(strings.ToLower(out), "zzq") {
				t.Errorf("log should name %s and never its value: %s", tc.variable, out)
			}
			switch tc.variable {
			case "BLACKHOLECAST_SHARE_HOST":
				if rec := sendHost(h, "GET", testShareHost, "/podabc234", "", nil); rec.Code != 404 {
					t.Errorf("an invalid host must leave the share host off: %d", rec.Code)
				}
			case "BLACKHOLECAST_SHARE_APPLE_TEAM_ID", "BLACKHOLECAST_SHARE_APPLE_BUNDLE_ID":
				if rec := sendHost(h, "GET", testShareHost, "/.well-known/apple-app-site-association", "", nil); rec.Code != 404 {
					t.Errorf("aasa: %d", rec.Code)
				}
				if rec := sendHost(h, "GET", testShareHost, "/.well-known/assetlinks.json", "", nil); rec.Code != 200 {
					t.Errorf("the Android half is independent: %d", rec.Code)
				}
			default:
				if rec := sendHost(h, "GET", testShareHost, "/.well-known/assetlinks.json", "", nil); rec.Code != 404 {
					t.Errorf("assetlinks: %d", rec.Code)
				}
				if rec := sendHost(h, "GET", testShareHost, "/.well-known/apple-app-site-association", "", nil); rec.Code != 200 {
					t.Errorf("the Apple half is independent: %d", rec.Code)
				}
			}
		})
	}
}

// The root of the share host is a documented route: a redirect to the landing
// page in the visitor's language. On the API host it is not a route.
func TestShareHostRootRedirectsToTheLocalizedLanding(t *testing.T) {
	h := shareServer(shareEnv(nil), seededStore(t))
	for accept, want := range map[string]string{"": "https://blackholecast.com/", "es-ES,es;q=0.9": "https://blackholecast.com/es/", "ca": "https://blackholecast.com/ca/"} {
		rec := sendHost(h, "GET", testShareHost, "/", "", map[string]string{"Accept-Language": accept})
		if rec.Code != http.StatusFound || rec.Header().Get("Location") != want {
			t.Errorf("%q: %d %q, want 302 %s", accept, rec.Code, rec.Header().Get("Location"), want)
		}
	}
	if rec := sendHost(h, "GET", testAPIHost, "/", "", nil); rec.Code != 404 {
		t.Errorf("API host root: %d", rec.Code)
	}
}
