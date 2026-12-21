package errsummary_test

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
)

// timedServe runs one GET through the middleware; the handler "takes" d on the
// counters' clock.
func timedServe(c *errsummary.Counters, cur *time.Time, path string, status int, d time.Duration) {
	h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		*cur = cur.Add(d)
		w.WriteHeader(status)
	}))
	h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", path, nil))
}

func TestWrapCountsSyncSearchDiscoverAndRadioRequests(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	for path, n := range map[string]int{
		"/v1/sync":                       3,
		"/v1/search/podcasts":            2,
		"/v1/discover/home":              1,
		"/v1/discover/trending":          2,
		"/v1/discover/categories":        3,
		"/v1/discover/newshows":          4,
		"/v1/discover/byperson":          5,
		"/v1/podcasts/byguid":            6,
		"/v1/radio/search":               7,
		"/v1/radio/stations/abc":         8,
		"/v1/radio/featured":             9, // not a counted group
		"/v1/auth/code":                  9,
		"/v1/discover/trending/../home/": 0,
	} {
		for i := 0; i < n; i++ {
			serve(c, path, 200)
		}
	}
	serve(c, "/v1/search/podcasts", 503) // failed requests count too
	serve(c, "/v1/sync/", 401)
	s := c.SnapshotAndReset()
	if s.SyncRequests != 4 {
		t.Errorf("sync = %d, want 4", s.SyncRequests)
	}
	want := map[string]int{"search": 3, "discover.home": 1, "discover.trending": 2, "discover.categories": 3,
		"discover.newshows": 4, "discover.byperson": 5, "discover.byguid": 6, "radio.search": 7, "radio.station": 8}
	if len(s.Usage) != len(want) {
		t.Errorf("usage = %v", s.Usage)
	}
	for k, v := range want {
		if s.Usage[k] != v {
			t.Errorf("usage[%s] = %d, want %d", k, s.Usage[k], v)
		}
	}
	if again := c.SnapshotAndReset(); again.SyncRequests != 0 || len(again.Usage) != 0 {
		t.Errorf("not reset: %+v", again)
	}
}

func TestAccountAndSubmissionCountersAreCountedMergedAndReset(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	c.AccountCreated()
	c.AccountCreated()
	c.AccountDeleted()
	c.Submission(errsummary.Submitted)
	c.Submission(errsummary.Submitted)
	c.Submission(errsummary.Added)
	c.Submission(errsummary.Refused)
	c.Submission("anything else") // not a fixed category: ignored
	s := c.SnapshotAndReset()
	if s.NewAccounts != 2 || s.DeletedAccounts != 1 {
		t.Errorf("accounts = %d new, %d deleted", s.NewAccounts, s.DeletedAccounts)
	}
	if s.Submissions[errsummary.Submitted] != 2 || s.Submissions[errsummary.Added] != 1 || s.Submissions[errsummary.Refused] != 1 || len(s.Submissions) != 3 {
		t.Errorf("submissions = %v", s.Submissions)
	}
	if s.Failed() {
		t.Error("overview counters must not trigger a report")
	}
	if again := c.SnapshotAndReset(); again.NewAccounts != 0 || again.DeletedAccounts != 0 || len(again.Submissions) != 0 {
		t.Errorf("not reset: %+v", again)
	}
	c.AccountCreated()
	c.Merge(s)
	if m := c.SnapshotAndReset(); m.NewAccounts != 3 || m.DeletedAccounts != 1 || m.Submissions[errsummary.Submitted] != 2 {
		t.Errorf("merged = %+v", m)
	}
	var nilCounters *errsummary.Counters
	nilCounters.AccountCreated()
	nilCounters.AccountDeleted()
	nilCounters.Submission(errsummary.Added)
}

func TestLatencyP95PerEndpointGroup(t *testing.T) {
	cur := t0
	c := errsummary.New(func() time.Time { return cur })
	for i := 0; i < 95; i++ {
		timedServe(c, &cur, "/v1/search/podcasts", 200, 3*time.Millisecond)
	}
	for i := 0; i < 5; i++ {
		timedServe(c, &cur, "/v1/search/podcasts", 200, 3*time.Second)
	}
	for i := 0; i < 94; i++ { // 6 slow of 100: the 95th request is a slow one
		timedServe(c, &cur, "/v1/discover/home", 200, 3*time.Millisecond)
	}
	for i := 0; i < 6; i++ {
		timedServe(c, &cur, "/v1/discover/home", 500, 3*time.Second)
	}
	timedServe(c, &cur, "/v1/sync", 200, 40*time.Millisecond)
	timedServe(c, &cur, "/v1/auth/token", 200, 40*time.Millisecond)
	timedServe(c, &cur, "/v1/account", 200, 40*time.Millisecond)
	timedServe(c, &cur, "/v1/shares", 200, 600*time.Millisecond)
	timedServe(c, &cur, "/v1/radio/search", 200, 20*time.Second) // beyond the last bucket
	timedServe(c, &cur, "/health", 200, 0)
	s := c.SnapshotAndReset()

	for group, want := range map[string]struct {
		n  int
		ms int
		of bool
	}{
		"search":        {100, 5, false},
		"discover":      {100, 5000, false},
		"accounts/sync": {3, 50, false},
		"shares":        {1, 1000, false},
		"radio":         {1, 0, true},
		"other":         {1, 5, false},
	} {
		h := s.Latency[group]
		ms, over := h.P95()
		if h.Count() != want.n || ms != want.ms || over != want.of {
			t.Errorf("%s: count=%d p95=%d over=%v, want %+v", group, h.Count(), ms, over, want)
		}
	}
	var empty errsummary.Histogram
	if ms, over := empty.P95(); ms != 0 || over || empty.Count() != 0 {
		t.Errorf("empty histogram: %d %v", ms, over)
	}
	if again := c.SnapshotAndReset(); len(again.Latency) != 0 {
		t.Errorf("latency not reset: %v", again.Latency)
	}
}

func TestLatencyIsBoundedAndMerged(t *testing.T) {
	cur := t0
	c := errsummary.New(func() time.Time { return cur })
	for i := 0; i < 2000; i++ {
		timedServe(c, &cur, "/x"+strings.Repeat("a", i%50)+"/"+string(rune('a'+i%26)), 200, time.Duration(i)*time.Millisecond)
	}
	s := c.SnapshotAndReset()
	if len(s.Latency) > 6 || len(s.Usage) != 0 {
		t.Errorf("groups = %d, usage = %v: unbounded by path", len(s.Latency), s.Usage)
	}
	timedServe(c, &cur, "/v1/search/podcasts", 200, 30*time.Millisecond)
	c.Merge(s)
	m := c.SnapshotAndReset()
	if m.Latency["other"].Count() != 2000 || m.Latency["search"].Count() != 1 {
		t.Errorf("merged = %v", m.Latency)
	}
}

func TestWrapSharesGroupTimesTheShareHostPages(t *testing.T) {
	cur := t0
	c := errsummary.New(func() time.Time { return cur })
	h := c.WrapShareHost(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		cur = cur.Add(7 * time.Millisecond)
	}))
	h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/abc123", nil))
	s := c.SnapshotAndReset()
	if s.Requests != 1 || s.Latency["shares"].Count() != 1 || len(s.Latency) != 1 || len(s.Usage) != 0 || s.SyncRequests != 0 {
		t.Errorf("snapshot = %+v", s)
	}
}

func overviewSnapshot() errsummary.Snapshot {
	var lat = map[string]errsummary.Histogram{}
	cur := t0
	c := errsummary.New(func() time.Time { return cur })
	timedServe(c, &cur, "/v1/sync", 200, 40*time.Millisecond)
	timedServe(c, &cur, "/v1/sync", 200, 200*time.Millisecond)
	timedServe(c, &cur, "/v1/search/podcasts", 200, 12*time.Second)
	lat = c.SnapshotAndReset().Latency
	return errsummary.Snapshot{
		Since:           time.Date(2026, 12, 6, 7, 0, 0, 0, time.UTC),
		Requests:        2000,
		NewAccounts:     3,
		DeletedAccounts: 1,
		SyncRequests:    340,
		Usage:           map[string]int{"search": 120, "discover.home": 40, "discover.byguid": 9, "radio.search": 7},
		Submissions:     map[string]int{errsummary.Submitted: 5, errsummary.Added: 3, errsummary.Refused: 1},
		Latency:         lat,
		Active:          errsummary.Reading{Value: 15, OK: true},
		DBSize:          errsummary.Reading{Value: 12_582_912 + 524_288, OK: true},
		ShowShares:      true,
		SharesCreated:   2,
		SharesTotal:     40,
		Shared: []errsummary.SharedItem{
			{Kind: "episode", Title: "Episode one", PodcastTitle: "The Show", URL: "https://share.example.org/epi123"},
			{Kind: "radio", Title: "Radio Uno", URL: "https://share.example.org/rad456"},
		},
		SharedOK: true,
	}
}

func TestFormatFullReportExact(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	s := overviewSnapshot()
	s.Since = now.Add(-24 * time.Hour)
	subject, body := errsummary.Format(s, "v1.2.3", now, now.Add(-(3*24*time.Hour + 4*time.Hour + 5*time.Minute)))
	if want := "BlackholeCast server report 2026-12-07: 0 errors"; subject != want {
		t.Errorf("subject = %q, want %q", subject, want)
	}
	want := `BlackholeCast server report 2026-12-07

Window: last 24 h, ending 2026-12-07 07:00 UTC
Server: v1.2.3, up 3d 4h 5m
Requests: 2000
No errors in this window.
Share links created: 2
Share links stored: 40

Accounts and sync
  New accounts       3
  Deleted accounts   1
  Active accounts    15
  Sync requests      340

Search and discover
  Search             120
  Discover home      40
  Discover trending  0
  Discover category  0
  Discover new shows 0
  Discover by person 0
  Discover by guid   9
  Podcast Index      5 submitted, 3 added, 1 refused
  Radio search       7
  Radio station      0

Server health
  Database size      12.5 MiB
  Response time p95 per endpoint group
  accounts/sync      2 req  <= 250 ms
  discover           0 req  -
  search             1 req  > 10000 ms
  shares             0 req  -
  radio              0 req  -
  other              0 req  -

Shared today
  episode: Episode one (The Show)
    https://share.example.org/epi123
  radio: Radio Uno
    https://share.example.org/rad456
`
	if body != want {
		t.Errorf("body mismatch\n got:\n%s\nwant:\n%s", body, want)
	}
}

func TestFormatShowsUnavailableAndNothingShared(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	s := errsummary.Snapshot{Since: now.Add(-24 * time.Hour), ShowShares: true, SharesTotal: -1, SharedOK: true}
	_, body := errsummary.Format(s, "v", now, now.Add(-time.Hour))
	for _, want := range []string{"  Active accounts    unavailable\n", "  Database size      unavailable\n", "Shared today\n  none\n", "  Sync requests      0\n"} {
		if !strings.Contains(body, want) {
			t.Errorf("missing %q in\n%s", want, body)
		}
	}
	s.SharedOK = false
	_, body = errsummary.Format(s, "v", now, now.Add(-time.Hour))
	if !strings.Contains(body, "Shared today\n  unavailable\n") {
		t.Errorf("shared unavailable: %s", body)
	}
	s.ShowShares = false
	_, body = errsummary.Format(s, "v", now, now.Add(-time.Hour))
	if strings.Contains(body, "Shared today") {
		t.Errorf("section shown with shares off: %s", body)
	}
}

func TestFormatStripsControlCharactersFromSharedTitles(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	s := errsummary.Snapshot{Since: now.Add(-24 * time.Hour), ShowShares: true, SharedOK: true,
		Shared: []errsummary.SharedItem{{Kind: "episode", Title: "Ti\ntle\x1b[31m\r\x00\u0085x", PodcastTitle: "Po\td", URL: "https://h/c"}}}
	_, body := errsummary.Format(s, "v", now, now.Add(-time.Hour))
	if !strings.Contains(body, "  episode: Title[31mx (Pod)\n") {
		t.Errorf("body = %q", body)
	}
	for _, r := range body {
		if r < ' ' && r != '\n' || r == 0x7f || (r >= 0x80 && r < 0xa0) {
			t.Errorf("control character %q in the body", r)
		}
	}
}

func fullReporter(c *errsummary.Counters, m *fakeMailer, now time.Time) *errsummary.Reporter {
	r := newReporter(c, m, fixedClock(now))
	r.ShareHost = "share.example.org"
	r.ShareTotal = func(context.Context) (int, error) { return 9, nil }
	r.ActiveAccounts = func(context.Context, time.Time) (int, error) { return 4, nil }
	r.DatabaseSize = func(context.Context) (int64, error) { return 2048, nil }
	r.RecentShares = func(context.Context, time.Time, int) ([]errsummary.Shared, error) {
		return []errsummary.Shared{{Kind: "podcast", Title: "Pod", Code: "abc123"}}, nil
	}
	return r
}

func TestSendNowReadsTheStoreAtSendTime(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	since := now.Add(-24 * time.Hour)
	c := errsummary.New(fixedClock(since))
	m := &fakeMailer{}
	r := fullReporter(c, m, now)
	var gotSince, gotSince2 time.Time
	var gotLimit int
	r.ActiveAccounts = func(_ context.Context, s time.Time) (int, error) { gotSince = s; return 4, nil }
	r.RecentShares = func(_ context.Context, s time.Time, limit int) ([]errsummary.Shared, error) {
		gotSince2, gotLimit = s, limit
		return []errsummary.Shared{{Kind: "podcast", Title: "Pod", Code: "abc123"}}, nil
	}
	if err := r.SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if !gotSince.Equal(since) || !gotSince2.Equal(since) || gotLimit != 5 {
		t.Errorf("window start = %v / %v, limit %d", gotSince, gotSince2, gotLimit)
	}
	for _, want := range []string{"  Active accounts    4\n", "  Database size      2.0 KiB\n", "Shared today\n  podcast: Pod\n    https://share.example.org/abc123\n"} {
		if !strings.Contains(m.sent[0].Text, want) {
			t.Errorf("missing %q in\n%s", want, m.sent[0].Text)
		}
	}
}

func TestAFailedStoreReadShowsUnavailableAndNeverBlocksTheSend(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	m := &fakeMailer{}
	r := fullReporter(c, m, now)
	boom := errors.New("db down at postgres://u:secret@host")
	r.ActiveAccounts = func(context.Context, time.Time) (int, error) { return 0, boom }
	r.DatabaseSize = func(context.Context) (int64, error) { return 0, boom }
	r.RecentShares = func(context.Context, time.Time, int) ([]errsummary.Shared, error) { return nil, boom }
	if err := r.SendNow(context.Background()); err != nil || len(m.sent) != 1 {
		t.Fatalf("err=%v sent=%d", err, len(m.sent))
	}
	body := m.sent[0].Text
	for _, want := range []string{"  Active accounts    unavailable\n", "  Database size      unavailable\n", "Shared today\n  unavailable\n"} {
		if !strings.Contains(body, want) {
			t.Errorf("missing %q in\n%s", want, body)
		}
	}
	if strings.Contains(body, "secret") || strings.Contains(body, "postgres://") {
		t.Errorf("error text leaked: %s", body)
	}
}

func TestMissingStoreReadersShowUnavailable(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	m := &fakeMailer{}
	r := newReporter(c, m, fixedClock(now))
	r.ShareTotal = func(context.Context) (int, error) { return 1, nil }
	if err := r.SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"  Active accounts    unavailable\n", "  Database size      unavailable\n", "Shared today\n  unavailable\n"} {
		if !strings.Contains(m.sent[0].Text, want) {
			t.Errorf("missing %q in\n%s", want, m.sent[0].Text)
		}
	}
}

func TestFailedSendKeepsTheOverviewCounts(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	c.AccountCreated()
	c.Submission(errsummary.Added)
	serve(c, "/v1/sync", 200)
	m := &fakeMailer{err: errors.New("down")}
	if err := fullReporter(c, m, now).SendNow(context.Background()); err == nil {
		t.Fatal("want the mailer error")
	}
	s := c.SnapshotAndReset()
	if s.NewAccounts != 1 || s.Submissions[errsummary.Added] != 1 || s.SyncRequests != 1 || s.Latency["accounts/sync"].Count() != 1 {
		t.Errorf("kept = %+v", s)
	}
}

func TestReportHasNoPersonalData(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {}))
	req := httptest.NewRequest("POST", "/v1/auth/token?email=jane@example.com", strings.NewReader(`{"email":"jane@example.com"}`))
	req.RemoteAddr = "203.0.113.9:4000"
	req.Header.Set("Authorization", "Bearer tok-secret")
	req.Header.Set("X-Device-Id", "dev-777")
	h.ServeHTTP(httptest.NewRecorder(), req)
	c.AccountCreated()
	m := &fakeMailer{}
	if err := fullReporter(c, m, now).SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"jane", "example.com/", "203.0.113", "tok-secret", "dev-777", "@"} {
		if strings.Contains(m.sent[0].Text, bad) {
			t.Errorf("report contains %q:\n%s", bad, m.sent[0].Text)
		}
	}
}

func TestServerErrorsAreCountedByRouteTemplate(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/radio/stations/{id}", func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(503) })
	mux.HandleFunc("GET /v1/ok/{id}", func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(404) })
	mux.HandleFunc("/v1/limited", func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(429) })
	h := c.Wrap(mux)
	for _, p := range []string{"/v1/radio/stations/secret-id-1?email=a@example.com", "/v1/radio/stations/secret-id-2", "/v1/ok/x"} {
		h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", p, nil))
	}
	h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("POST", "/v1/limited", nil))
	s := c.SnapshotAndReset()
	want := map[string]int{"503 GET /v1/radio/stations/{id}": 2, "429 /v1/limited": 1}
	if len(s.Routes) != len(want) {
		t.Fatalf("routes = %v", s.Routes)
	}
	for k, v := range want {
		if s.Routes[k] != v {
			t.Errorf("routes[%q] = %d, want %d (%v)", k, s.Routes[k], v, s.Routes)
		}
	}
	if again := c.SnapshotAndReset(); len(again.Routes) != 0 {
		t.Errorf("not reset: %v", again.Routes)
	}
	// A 5xx with no matched route is one fixed name.
	serve(c, "/anything/with/id-123", 500)
	if got := c.SnapshotAndReset().Routes; len(got) != 1 || got["500 (no route)"] != 1 {
		t.Errorf("unmatched = %v", got)
	}
}

func TestRouteCountsAreBoundedAndMerged(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	for i := 0; i < 500; i++ {
		h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			r.Pattern = "GET /v1/r" + strings.Repeat("x", i)
			w.WriteHeader(500)
		}))
		h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/", nil))
	}
	s := c.SnapshotAndReset()
	if len(s.Routes) > 51 || s.Routes["500 (other routes)"] == 0 {
		t.Errorf("%d route keys, other = %d", len(s.Routes), s.Routes["500 (other routes)"])
	}
	serve(c, "/v1/sync", 503)
	c.Merge(s)
	if got := c.SnapshotAndReset().Routes; got["500 (other routes)"] != s.Routes["500 (other routes)"] || got["503 (no route)"] != 1 {
		t.Errorf("merged = %v", got)
	}
}

func TestFormatListsRoutesBehindServerErrors(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	s := errsummary.Snapshot{Since: now.Add(-24 * time.Hour), Requests: 9,
		Status: map[string]map[string]int{"other": {"5xx": 3, "503": 3}},
		Routes: map[string]int{"503 GET /v1/radio/featured": 2, "503 GET /v1/a/{id}": 2, "429 /v1/x": 1,
			"500 a": 1, "500 b": 1, "500 c": 1}}
	_, body := errsummary.Format(s, "v", now, now.Add(-time.Hour))
	want := `
HTTP errors by route group
Group          4xx   5xx  Notable codes
other            0     3  503: 3

Routes behind 5xx and 429 (top 5)
  503 GET /v1/a/{id}: 2
  503 GET /v1/radio/featured: 2
  429 /v1/x: 1
  500 a: 1
  500 b: 1
`
	if !strings.Contains(body, want) {
		t.Errorf("body = %s", body)
	}
}

func TestServerNameIsInTheSubjectAndTitle(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	serve(c, "/v1/sync", 500)
	m := &fakeMailer{}
	r := newReporter(c, m, fixedClock(now))
	r.Name = "api.blackholecast.com"
	if err := r.SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if want := "BlackholeCast server report api.blackholecast.com 2026-12-07: 1 error"; m.sent[0].Subject != want {
		t.Errorf("subject = %q, want %q", m.sent[0].Subject, want)
	}
	if !strings.HasPrefix(m.sent[0].Text, "BlackholeCast server report api.blackholecast.com 2026-12-07\n\nWindow:") {
		t.Errorf("title = %q", m.sent[0].Text[:80])
	}
	if m.sent[0].IdempotencyKey != "server-report-2026-12-07" {
		t.Errorf("key = %q", m.sent[0].IdempotencyKey)
	}
}

func TestSharedURLNeedsTheShareHost(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	m := &fakeMailer{}
	r := fullReporter(c, m, now)
	r.ShareHost = ""
	if err := r.SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(m.sent[0].Text, "  podcast: Pod\n    abc123\n") || strings.Contains(m.sent[0].Text, "https:///") {
		t.Errorf("body = %s", m.sent[0].Text)
	}
}
