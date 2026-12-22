package httpapi_test

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
)

// T7: the default anonymous per-IP budgets are 120 a minute (share creation
// 120 an hour), because one carrier address fronts many users (CGNAT).
const defaultAnonBudget = 120

// wantBudget sends requests through send (always one client IP) and checks
// that the first budget pass (anything but 429) and the next one is 429 with
// the rate_limited code and Retry-After.
func wantBudget(t *testing.T, budget int, send func() *httptest.ResponseRecorder) {
	t.Helper()
	for i := 1; i <= budget; i++ {
		if rec := send(); rec.Code == http.StatusTooManyRequests {
			t.Fatalf("request %d of %d answered 429, want it to pass", i, budget)
		}
	}
	rec := send()
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("request %d status = %d, want 429", budget+1, rec.Code)
	}
	if c := errorCode(t, rec); c != "rate_limited" {
		t.Errorf("code = %q, want rate_limited", c)
	}
	if rec.Header().Get("Retry-After") == "" {
		t.Error("missing Retry-After")
	}
}

func TestDefaultAnonymousPerMinuteBudgetIs120(t *testing.T) {
	clock := &testClock{t: t0}
	shares := func() http.Handler {
		return httpapi.NewHandler(httpapi.WithShares(newShares()), httpapi.WithShareHost(shareHost), httpapi.WithClock(clock.now))
	}
	cases := []struct {
		name string
		h    http.Handler
		path string
	}{
		{"search", httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithClock(clock.now)), "/v1/search/podcasts?q=x"},
		{"discover", httpapi.NewHandler(httpapi.WithDiscoverer(&fakeDiscoverer{}), httpapi.WithClock(clock.now)), trendingURL},
		{"radio", httpapi.NewHandler(httpapi.WithRadio(&fakeRadio{}), httpapi.WithClock(clock.now)), featuredRadioURL},
		{"announcements", httpapi.NewHandler(httpapi.WithAnnouncements(newAnnStore(t)), httpapi.WithClock(clock.now)), "/v1/announcements"},
		{"share read", shares(), "/v1/shares/abcdefgh"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			wantBudget(t, defaultAnonBudget, func() *httptest.ResponseRecorder { return do(c.h, c.path, "192.0.2.1:1") })
			if rec := do(c.h, c.path, "192.0.2.2:1"); rec.Code == http.StatusTooManyRequests {
				t.Error("another IP must have its own budget")
			}
		})
	}
}

func TestDefaultShareCreateBudgetIs120PerHour(t *testing.T) {
	clock := &testClock{t: t0}
	h := httpapi.NewHandler(httpapi.WithShares(newShares()), httpapi.WithShareHost(shareHost), httpapi.WithClock(clock.now))
	wantBudget(t, defaultAnonBudget, func() *httptest.ResponseRecorder {
		return postShare(h, episodeBody(nil), "192.0.2.1:1")
	})
	if rec := postShare(h, episodeBody(nil), "192.0.2.2:1"); rec.Code == http.StatusTooManyRequests {
		t.Error("another IP must have its own budget")
	}
	clock.t = clock.t.Add(time.Hour + time.Second)
	if rec := postShare(h, episodeBody(nil), "192.0.2.1:1"); rec.Code == http.StatusTooManyRequests {
		t.Error("the budget must come back after the hour")
	}
}

// The raised budgets do not touch the limiter of rejected app tokens: it
// stays at 30 a minute per client IP.
func TestRejectedAppTokenBudgetStaysAt30(t *testing.T) {
	clock := &testClock{t: t0}
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken("tok"), httpapi.WithClock(clock.now))
	for i := 1; i <= 30; i++ {
		if rec := do(h, "/v1/search/podcasts?q=x", "192.0.2.1:1"); rec.Code != http.StatusUnauthorized {
			t.Fatalf("rejected request %d status = %d, want 401", i, rec.Code)
		}
	}
	if rec := do(h, "/v1/search/podcasts?q=x", "192.0.2.1:1"); rec.Code != http.StatusTooManyRequests {
		t.Fatalf("rejected request 31 status = %d, want 429", rec.Code)
	}
}
