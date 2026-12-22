package errsummary_test

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/mailer"
)

var t0 = time.Date(2026, 12, 6, 10, 30, 0, 0, time.UTC)

func fixedClock(t time.Time) func() time.Time { return func() time.Time { return t } }

// serve runs one request through the counting middleware around a handler
// that answers status.
func serve(c *errsummary.Counters, path string, status int) {
	h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(status) }))
	h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", path, nil))
}

func TestWrapCountsStatusClassesPerRouteGroup(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	for path, statuses := range map[string][]int{
		"/v1/sync":              {200, 401, 500},
		"/v1/auth/code":         {202, 429, 429},
		"/v1/auth/token":        {400},
		"/v1/search/podcasts":   {200, 502},
		"/v1/discover/trending": {503},
		"/v1/transcripts/abc":   {413, 404},
		"/health":               {200},
		"/v1/podcasts/submit":   {500},
		"/nope":                 {404},
	} {
		for _, s := range statuses {
			serve(c, path, s)
		}
	}
	s := c.SnapshotAndReset()
	if s.Requests != 15 {
		t.Errorf("requests = %d, want 15", s.Requests)
	}
	want := map[string]map[string]int{
		"sync":        {"4xx": 1, "5xx": 1, "401": 1, "500": 1},
		"auth":        {"4xx": 3, "429": 2},
		"search":      {"5xx": 1, "502": 1},
		"discover":    {"5xx": 1, "503": 1},
		"transcripts": {"4xx": 2, "413": 1},
		"other":       {"4xx": 1, "5xx": 1, "500": 1},
	}
	// "other" holds /v1/podcasts/submit (500) and /nope (404).
	for g, keys := range want {
		for k, n := range keys {
			if s.Status[g][k] != n {
				t.Errorf("status[%s][%s] = %d, want %d", g, k, s.Status[g][k], n)
			}
		}
		if len(s.Status[g]) != len(keys) {
			t.Errorf("status[%s] = %v, want %v", g, s.Status[g], keys)
		}
	}
	if len(s.Status) != len(want) {
		t.Errorf("groups = %v", s.Status)
	}
	if got := s.Errors(); got != 6 { // 5xx: sync, search, discover, other; 429: auth x2
		t.Errorf("Errors() = %d, want 6", got)
	}
}

func TestWrapTreatsAHandlerThatNeverSetsAStatusAs200(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("ok")) }))
	h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/v1/sync", nil))
	s := c.SnapshotAndReset()
	if s.Requests != 1 || len(s.Status) != 0 || s.Failed() {
		t.Errorf("snapshot = %+v", s)
	}
}

func TestGroupUsesTheCleanedPathAndWholeSegments(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	serve(c, "/x/../v1/sync", 500)
	serve(c, "/v1/syncfoo", 500)
	serve(c, "/v1/sync/extra", 500)
	s := c.SnapshotAndReset()
	if s.Status["sync"]["5xx"] != 2 || s.Status["other"]["5xx"] != 1 {
		t.Errorf("status = %v", s.Status)
	}
}

func TestExplicitCountersAndSnapshotAndReset(t *testing.T) {
	now := t0
	c := errsummary.New(func() time.Time { return now })
	c.MailFailure("status")
	c.MailFailure("status")
	c.MailFailure("network")
	c.StoreError("authenticate")
	c.TokenRejected()
	c.TokenRejected()
	serve(c, "/v1/sync", 200)

	now = t0.Add(5 * time.Hour)
	s := c.SnapshotAndReset()
	if !s.Since.Equal(t0) {
		t.Errorf("Since = %v, want %v", s.Since, t0)
	}
	if s.Requests != 1 || s.MailFailures["status"] != 2 || s.MailFailures["network"] != 1 ||
		s.StoreErrors["authenticate"] != 1 || s.TokenRejections != 2 {
		t.Errorf("snapshot = %+v", s)
	}
	if s.Errors() != 6 || !s.Failed() {
		t.Errorf("Errors() = %d Failed() = %v", s.Errors(), s.Failed())
	}

	again := c.SnapshotAndReset()
	if again.Requests != 0 || len(again.Status) != 0 || len(again.MailFailures) != 0 ||
		len(again.StoreErrors) != 0 || again.TokenRejections != 0 || again.Failed() {
		t.Errorf("not reset: %+v", again)
	}
	if !again.Since.Equal(now) {
		t.Errorf("new window starts %v, want %v", again.Since, now)
	}
}

func TestSnapshotIsACopy(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	serve(c, "/v1/sync", 500)
	s := c.SnapshotAndReset()
	serve(c, "/v1/sync", 500)
	if s.Status["sync"]["5xx"] != 1 {
		t.Errorf("snapshot changed after reset: %v", s.Status)
	}
}

func TestPlainClientErrorsDoNotTrigger(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	serve(c, "/nope", 404)
	serve(c, "/v1/auth/token", 400)
	serve(c, "/v1/sync", 401)
	serve(c, "/v1/transcripts/x", 413)
	s := c.SnapshotAndReset()
	if s.Failed() || s.Errors() != 0 {
		t.Errorf("Failed() = %v Errors() = %d with only 4xx", s.Failed(), s.Errors())
	}
	serve(c, "/v1/search/podcasts", 429)
	if s := c.SnapshotAndReset(); !s.Failed() || s.Errors() != 1 {
		t.Errorf("a 429 must trigger: Failed() = %v Errors() = %d", s.Failed(), s.Errors())
	}
	serve(c, "/v1/sync", 500)
	if s := c.SnapshotAndReset(); !s.Failed() || s.Errors() != 1 {
		t.Errorf("a 5xx must trigger: Errors() = %d", s.Errors())
	}
}

func TestOnlyStoreErrorsOrRejectionsCountAsFailures(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	c.StoreError("sync")
	if s := c.SnapshotAndReset(); !s.Failed() {
		t.Error("a store error alone is not a failure")
	}
	c.TokenRejected()
	if s := c.SnapshotAndReset(); !s.Failed() {
		t.Error("a token rejection alone is not a failure")
	}
}

func TestNilCountersAreSafe(t *testing.T) {
	var c *errsummary.Counters
	c.MailFailure("network")
	c.StoreError("x")
	c.TokenRejected()
}

func TestCountersAreSafeForConcurrentUse(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	var wg sync.WaitGroup
	for i := 0; i < 50; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := 0; j < 20; j++ {
				serve(c, "/v1/sync", 500)
				c.MailFailure("network")
				c.SnapshotAndReset()
			}
		}()
	}
	wg.Wait()
}

func TestWrapKeepsFlusherAvailable(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	var flushed bool
	h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		flushed = http.NewResponseController(w).Flush() == nil
	}))
	h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/health", nil))
	if !flushed {
		t.Error("Flush is not reachable through the wrapper")
	}
}

// ---- report format ----

func fullSnapshot() errsummary.Snapshot {
	return errsummary.Snapshot{
		Since:    time.Date(2026, 12, 6, 7, 0, 0, 0, time.UTC),
		Requests: 12345,
		Status: map[string]map[string]int{
			"sync":     {"4xx": 3, "5xx": 2, "401": 2, "429": 1, "500": 2},
			"auth":     {"4xx": 10, "429": 4, "401": 6},
			"discover": {"5xx": 1, "502": 1},
		},
		MailFailures:    map[string]int{"status": 2, "network": 1},
		StoreErrors:     map[string]int{"sync": 1, "authenticate": 2},
		TokenRejections: 7,
	}
}

func TestFormatSubjectAndBodyExact(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	started := now.Add(-(3*24*time.Hour + 4*time.Hour + 5*time.Minute))
	s := fullSnapshot()
	s.Since = now.Add(-24 * time.Hour)
	subject, body := errsummary.Format(s, "v1.2.3", now, started)
	if want := "BlackholeCast server report 2026-12-07: 21 errors"; subject != want {
		t.Errorf("subject = %q, want %q", subject, want)
	}
	want := `BlackholeCast server report 2026-12-07

Window: last 24 h, ending 2026-12-07 07:00 UTC
Server: v1.2.3, up 3d 4h 5m
Started: 2026-12-04 02:55 UTC
Requests: 12345

HTTP errors by route group
Group          4xx   5xx  Notable codes
sync             3     2  401: 2, 429: 1, 500: 2
auth            10     0  401: 6, 429: 4
discover         0     1  502: 1

Mail send failures
  network: 1
  status: 2

Store errors
  authenticate: 2
  sync: 1

App token rejections: 7

Accounts and sync
  New accounts       0
  Deleted accounts   0
  Active accounts    unavailable
  Sync requests      0

Search and discover
  Search             0
  Discover home      0
  Discover trending  0
  Discover category  0
  Discover new shows 0
  Discover by person 0
  Discover by guid   0
  Podcast Index      0 submitted, 0 added, 0 refused
  Radio search       0
  Radio station      0

Server health
  Database size      unavailable
  Response time p95 per endpoint group
  accounts/sync      0 req  -
  discover           0 req  -
  search             0 req  -
  shares             0 req  -
  radio              0 req  -
  other              0 req  -
`
	if body != want {
		t.Errorf("body mismatch\n got:\n%s\nwant:\n%s", body, want)
	}
}

func TestFormatSaysSinceWhenTheWindowIsShorter(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	s := errsummary.Snapshot{Since: time.Date(2026, 12, 6, 21, 15, 0, 0, time.UTC), Requests: 4,
		Status: map[string]map[string]int{"other": {"4xx": 1, "404": 1, "5xx": 1, "500": 1}}}
	subject, body := errsummary.Format(s, "dev", now, now.Add(-time.Hour))
	if subject != "BlackholeCast server report 2026-12-07: 1 error" {
		t.Errorf("subject = %q", subject)
	}
	if !strings.Contains(body, "Window: since 2026-12-06 21:15 UTC (shorter than 24 h, the counters restart with the server)\n") {
		t.Errorf("body = %s", body)
	}
	if !strings.Contains(body, "up 1h 0m") {
		t.Errorf("uptime missing: %s", body)
	}
	if strings.Contains(body, "Mail send failures") || strings.Contains(body, "Store errors") || strings.Contains(body, "App token") {
		t.Errorf("empty sections printed: %s", body)
	}
	if !strings.Contains(body, "other") || !strings.Contains(body, "404: 1") {
		t.Errorf("table row missing: %s", body)
	}
}

// ---- schedule ----

func TestNextRun(t *testing.T) {
	at := func(d, h, m int) time.Time { return time.Date(2026, 12, d, h, m, 0, 0, time.UTC) }
	for name, tc := range map[string]struct {
		now  time.Time
		hour int
		want time.Time
	}{
		"before today's hour":       {at(6, 5, 59), 7, at(6, 7, 0)},
		"exactly at the hour":       {at(6, 7, 0), 7, at(7, 7, 0)},
		"after today's hour":        {at(6, 7, 1), 7, at(7, 7, 0)},
		"across midnight":           {at(6, 23, 30), 0, at(7, 0, 0)},
		"hour 0 just after":         {at(6, 0, 0), 0, at(7, 0, 0)},
		"late hour, next day":       {at(6, 23, 59), 23, at(7, 23, 0)},
		"month end":                 {at(31, 12, 0), 7, time.Date(2027, 1, 1, 7, 0, 0, 0, time.UTC)},
		"non UTC input is read UTC": {time.Date(2026, 12, 6, 23, 30, 0, 0, time.FixedZone("x", -5*3600)), 7, at(7, 7, 0)},
	} {
		t.Run(name, func(t *testing.T) {
			if got := errsummary.NextRun(tc.now, tc.hour); !got.Equal(tc.want) {
				t.Errorf("NextRun = %v, want %v", got, tc.want)
			}
		})
	}
}

// ---- reporter ----

type fakeMailer struct {
	mu   sync.Mutex
	sent []mailer.Message
	err  error
}

func (m *fakeMailer) Send(_ context.Context, msg mailer.Message) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.sent = append(m.sent, msg)
	return m.err
}

func newReporter(c *errsummary.Counters, m mailer.Mailer, now func() time.Time) *errsummary.Reporter {
	return &errsummary.Reporter{Counters: c, Mailer: m, To: "ops@example.org", Hour: 7, Version: "v9", Started: t0, Now: now}
}

func TestSendNowMailsTheReportAndResets(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	serve(c, "/v1/sync", 500)
	m := &fakeMailer{}
	if err := newReporter(c, m, fixedClock(now)).SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(m.sent) != 1 {
		t.Fatalf("sent = %d", len(m.sent))
	}
	got := m.sent[0]
	if got.To != "ops@example.org" || got.Subject != "BlackholeCast server report 2026-12-07: 1 error" ||
		!strings.Contains(got.Text, "Server: v9, up ") || got.HTML != "" || got.IdempotencyKey != "server-report-2026-12-07" {
		t.Errorf("message = %+v", got)
	}
	if c.SnapshotAndReset().Failed() {
		t.Error("counters were not reset")
	}
}

func TestSendNowStillSendsForPlain4xxOnly(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	serve(c, "/wp-login.php", 404)
	serve(c, "/v1/auth/token", 400)
	m := &fakeMailer{}
	if err := newReporter(c, m, fixedClock(t0)).SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(m.sent) != 1 || !strings.HasSuffix(m.sent[0].Subject, ": 0 errors") {
		t.Fatalf("sent = %+v", m.sent)
	}
	if !strings.Contains(m.sent[0].Text, "No errors in this window.\n") || !strings.Contains(m.sent[0].Text, "HTTP errors by route group") {
		t.Errorf("body = %s", m.sent[0].Text)
	}
}

func TestSendNowMailsAfterOne429AndKeepsOther4xxInTheBody(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	serve(c, "/wp-login.php", 404)
	serve(c, "/v1/search/podcasts", 429)
	m := &fakeMailer{}
	if err := newReporter(c, m, fixedClock(t0)).SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(m.sent) != 1 || !strings.HasSuffix(m.sent[0].Subject, ": 1 error") {
		t.Fatalf("sent = %+v", m.sent)
	}
	if !strings.Contains(m.sent[0].Text, "other") || !strings.Contains(m.sent[0].Text, "search") {
		t.Errorf("4xx rows missing: %s", m.sent[0].Text)
	}
}

func TestSendNowSendsAQuietDayToo(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	for i := 0; i < 100; i++ {
		serveRoutes(c, realRoutes, "POST", "/v1/sync", 200)
	}
	m := &fakeMailer{}
	if err := newReporter(c, m, fixedClock(t0)).SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(m.sent) != 1 {
		t.Fatalf("sent %d emails on a quiet day, want 1", len(m.sent))
	}
	want := `BlackholeCast server report 2026-12-06

Window: since 2026-12-06 10:30 UTC (shorter than 24 h, the counters restart with the server)
Server: v9, up 0h 0m
Started: 2026-12-06 10:30 UTC
Requests: 100
No errors in this window.
`
	if got := m.sent[0]; got.Subject != "BlackholeCast server report 2026-12-06: 0 errors" || !strings.HasPrefix(got.Text, want) ||
		!strings.Contains(got.Text, "\nAccounts and sync\n") || !strings.Contains(got.Text, "  Sync requests      100\n") {
		t.Errorf("subject %q body:\n%s", got.Subject, got.Text)
	}
}

func TestSendNowReturnsTheMailerError(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	serve(c, "/v1/sync", 500)
	m := &fakeMailer{err: &mailer.Error{Kind: "status", Status: 403}}
	var me *mailer.Error
	if err := newReporter(c, m, fixedClock(t0)).SendNow(context.Background()); !errors.As(err, &me) {
		t.Errorf("err = %v", err)
	}
}

func TestReportNeverContainsRequestDetails(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	for _, p := range []string{
		"/v1/sync?email=victim@example.com&token=abc123SECRET",
		"/v1/transcripts/3f2a9c1e-uuid-secret-id",
		"/v1/auth/code/someone@example.com",
		"/user@example.com/Bearer-sk_live_9999",
		"/v1/search/podcasts?q=https://feeds.example.com/private/TOKEN42",
	} {
		h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(500) }))
		req := httptest.NewRequest("GET", p, nil)
		req.Header.Set("X-App-Token", "apptok-xyz")
		req.Header.Set("Authorization", "Bearer abc123SECRET")
		req.RemoteAddr = "203.0.113.77:4000"
		h.ServeHTTP(httptest.NewRecorder(), req)
	}
	_, body := errsummary.Format(c.SnapshotAndReset(), "v1", t0, t0)
	for _, bad := range []string{"example.com", "victim", "abc123", "SECRET", "uuid", "sk_live", "TOKEN42", "apptok", "203.0.113", "someone", "feeds", "?"} {
		if strings.Contains(body, bad) {
			t.Errorf("report contains %q:\n%s", bad, body)
		}
	}
}

// fakeTimer records the waits Run asks for and fires them on demand.
type fakeTimer struct {
	mu    sync.Mutex
	waits []time.Duration
	ch    chan time.Time
	asked chan struct{}
}

func newFakeTimer() *fakeTimer {
	return &fakeTimer{ch: make(chan time.Time), asked: make(chan struct{}, 10)}
}

func (f *fakeTimer) after(d time.Duration) <-chan time.Time {
	f.mu.Lock()
	f.waits = append(f.waits, d)
	f.mu.Unlock()
	f.asked <- struct{}{}
	return f.ch
}

func TestRunWaitsForTheNextHourSendsAndSchedulesTheNextDay(t *testing.T) {
	var mu sync.Mutex
	now := time.Date(2026, 12, 6, 22, 0, 0, 0, time.UTC)
	clock := func() time.Time { mu.Lock(); defer mu.Unlock(); return now }
	set := func(v time.Time) { mu.Lock(); now = v; mu.Unlock() }

	c := errsummary.New(clock)
	m := &fakeMailer{}
	r := newReporter(c, m, clock)
	ft := newFakeTimer()
	r.After = ft.after

	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { defer close(done); r.Run(ctx) }()

	<-ft.asked
	if ft.waits[0] != 9*time.Hour {
		t.Errorf("first wait = %v, want 9h (22:00 to 07:00 across midnight)", ft.waits[0])
	}
	serve(c, "/v1/sync", 500)
	set(time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC))
	ft.ch <- now

	<-ft.asked
	if ft.waits[1] != 24*time.Hour {
		t.Errorf("second wait = %v, want 24h", ft.waits[1])
	}
	// the next fire finds nothing failed: a quiet-day email still goes out
	set(time.Date(2026, 12, 8, 7, 0, 0, 0, time.UTC))
	ft.ch <- now
	<-ft.asked
	cancel()
	<-done
	m.mu.Lock()
	defer m.mu.Unlock()
	if len(m.sent) != 2 {
		t.Fatalf("emails = %d, want 2 (one per day, quiet or not)", len(m.sent))
	}
	if !strings.HasSuffix(m.sent[1].Subject, ": 0 errors") || m.sent[1].IdempotencyKey != "server-report-2026-12-08" {
		t.Errorf("quiet day email = %+v", m.sent[1])
	}
	if !strings.Contains(m.sent[0].Text, "since 2026-12-06 22:00 UTC") {
		t.Errorf("first window should say since the start:\n%s", m.sent[0].Text)
	}
}

func TestRunStopsOnShutdownWithoutSending(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	serve(c, "/v1/sync", 500)
	m := &fakeMailer{}
	r := newReporter(c, m, fixedClock(t0))
	ft := newFakeTimer()
	r.After = ft.after
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { defer close(done); r.Run(ctx) }()
	<-ft.asked
	cancel()
	<-done
	if len(m.sent) != 0 {
		t.Error("sent on shutdown")
	}
}

// ---- review advisories ----

func TestWrapCountsAnImplicit200AndIgnoresALaterWriteHeader(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte("body"))
		w.WriteHeader(http.StatusInternalServerError) // net/http ignores this
	}))
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest("GET", "/v1/sync", nil))
	s := c.SnapshotAndReset()
	if s.Requests != 1 || len(s.Status) != 0 || s.Failed() {
		t.Errorf("counted as an error: %+v", s)
	}
}

func TestWrapCountsAPanickingHandlerAs500AndRepanics(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	h := c.Wrap(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { panic("boom") }))
	func() {
		defer func() {
			if r := recover(); r != "boom" {
				t.Errorf("recovered %v, want the original panic value", r)
			}
		}()
		h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/v1/sync", nil))
	}()
	s := c.SnapshotAndReset()
	if s.Requests != 1 || s.Status["sync"]["5xx"] != 1 || s.Status["sync"]["500"] != 1 {
		t.Errorf("snapshot = %+v", s)
	}
}

func TestWrapKeepsTheStatusAlreadySentWhenTheHandlerPanicsLater(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	h := c.Wrap(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(200)
		panic("late")
	}))
	func() {
		defer func() { _ = recover() }()
		h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/v1/sync", nil))
	}()
	if s := c.SnapshotAndReset(); s.Requests != 1 || s.Failed() {
		t.Errorf("snapshot = %+v", s)
	}
}

func TestAFailedSendKeepsTheCountsAndTheEarlierSince(t *testing.T) {
	var mu sync.Mutex
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	clock := func() time.Time { mu.Lock(); defer mu.Unlock(); return now }
	set := func(v time.Time) { mu.Lock(); now = v; mu.Unlock() }

	c := errsummary.New(func() time.Time { return time.Date(2026, 12, 6, 7, 0, 0, 0, time.UTC) })
	serve(c, "/v1/sync", 500)
	c.MailFailure("network")
	m := &fakeMailer{err: &mailer.Error{Kind: "network"}}
	r := newReporter(c, m, clock)
	if err := r.SendNow(context.Background()); err == nil {
		t.Fatal("expected the send error")
	}
	if m.sent[0].IdempotencyKey != "server-report-2026-12-07" {
		t.Errorf("first key = %q", m.sent[0].IdempotencyKey)
	}

	// New activity after the failed send, then the next day's run.
	serve(c, "/v1/discover/trending", 502)
	set(time.Date(2026, 12, 8, 7, 0, 0, 0, time.UTC))
	m.err = nil
	if err := r.SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(m.sent) != 2 {
		t.Fatalf("sent = %d", len(m.sent))
	}
	got := m.sent[1]
	if got.IdempotencyKey != "server-report-2026-12-08" {
		t.Errorf("second key = %q", got.IdempotencyKey)
	}
	if !strings.HasSuffix(got.Subject, ": 3 errors") { // two 5xx and one mail failure
		t.Errorf("subject = %q", got.Subject)
	}
	for _, want := range []string{"since 2026-12-06 07:00 UTC", "sync", "discover", "network: 1", "Requests: 2"} {
		if !strings.Contains(got.Text, want) {
			t.Errorf("email lacks %q:\n%s", want, got.Text)
		}
	}
	if c.SnapshotAndReset().Failed() {
		t.Error("counters not reset after the successful send")
	}
}

func TestMergeAddsCountsAndKeepsTheEarlierSince(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	serve(c, "/v1/sync", 500)
	c.StoreError("sync")
	c.TokenRejected()
	old := c.SnapshotAndReset()
	later := t0.Add(24 * time.Hour)
	c2 := errsummary.New(fixedClock(later))
	serve(c2, "/v1/sync", 503)
	c2.StoreError("sync")
	c2.Merge(old)
	s := c2.SnapshotAndReset()
	if !s.Since.Equal(t0) || s.Requests != 2 || s.Status["sync"]["5xx"] != 2 || s.Status["sync"]["500"] != 1 ||
		s.Status["sync"]["503"] != 1 || s.StoreErrors["sync"] != 2 || s.TokenRejections != 1 {
		t.Errorf("merged = %+v", s)
	}
}

func TestFormatSaysSinceForALongerWindowToo(t *testing.T) {
	now := time.Date(2026, 12, 8, 7, 0, 0, 0, time.UTC)
	s := errsummary.Snapshot{Since: now.Add(-48 * time.Hour), Requests: 1, StoreErrors: map[string]int{"sync": 1}}
	_, body := errsummary.Format(s, "v", now, now.Add(-time.Hour))
	if !strings.Contains(body, "Window: since 2026-12-06 07:00 UTC (longer than 24 h, it includes a report that could not be sent)\n") {
		t.Errorf("body = %s", body)
	}
}

// ---- share links (T6 of odd/tasks/share-links.md) ----

func TestShareCreatedIsCountedMergedAndReset(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	c.ShareCreated()
	c.ShareCreated()
	s := c.SnapshotAndReset()
	if s.SharesCreated != 2 {
		t.Errorf("SharesCreated = %d, want 2", s.SharesCreated)
	}
	if s.Failed() || s.Errors() != 0 {
		t.Error("share links must not trigger a report")
	}
	if again := c.SnapshotAndReset(); again.SharesCreated != 0 {
		t.Errorf("not reset: %d", again.SharesCreated)
	}
	c.ShareCreated()
	c.Merge(s)
	if got := c.SnapshotAndReset().SharesCreated; got != 3 {
		t.Errorf("merged = %d, want 3", got)
	}
	var nilCounters *errsummary.Counters
	nilCounters.ShareCreated() // no-op, no panic
}

func TestFormatShowsTheShareLinkLines(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	s := errsummary.Snapshot{Since: now.Add(-24 * time.Hour), Requests: 5, StoreErrors: map[string]int{"sync": 1},
		ShowShares: true, SharesCreated: 4, SharesTotal: 120}
	_, body := errsummary.Format(s, "v1", now, now.Add(-time.Hour))
	want := "Requests: 5\nShare links created: 4\nShare links stored: 120\n"
	if !strings.Contains(body, want) {
		t.Errorf("body = %s", body)
	}
	s.SharesTotal = -1
	_, body = errsummary.Format(s, "v1", now, now.Add(-time.Hour))
	if !strings.Contains(body, "Share links created: 4\nShare links stored: unavailable\n") {
		t.Errorf("unavailable total: %s", body)
	}
	s.ShowShares = false
	_, body = errsummary.Format(s, "v1", now, now.Add(-time.Hour))
	if strings.Contains(body, "Share links") {
		t.Errorf("lines shown with shares off: %s", body)
	}
}

func TestSendNowAddsTheShareLinesAlsoOnAQuietDay(t *testing.T) {
	now := time.Date(2026, 12, 7, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	c.ShareCreated()
	m := &fakeMailer{}
	r := newReporter(c, m, fixedClock(now))
	r.ShareTotal = func(context.Context) (int, error) { return 9, nil }
	if err := r.SendNow(context.Background()); err != nil || len(m.sent) != 1 {
		t.Fatalf("quiet window: err=%v sent=%d", err, len(m.sent))
	}
	if !strings.Contains(m.sent[0].Text, "No errors in this window.\nShare links created: 1\nShare links stored: 9\n") {
		t.Errorf("quiet body = %s", m.sent[0].Text)
	}

	c.ShareCreated()
	c.ShareCreated()
	serve(c, "/v1/sync", 500)
	if err := r.SendNow(context.Background()); err != nil || len(m.sent) != 2 {
		t.Fatalf("err=%v sent=%d", err, len(m.sent))
	}
	if !strings.Contains(m.sent[1].Text, "Share links created: 2\nShare links stored: 9\n") || strings.Contains(m.sent[1].Text, "No errors") {
		t.Errorf("body = %s", m.sent[0].Text)
	}

	c.ShareCreated()
	serve(c, "/v1/sync", 500)
	r.ShareTotal = func(context.Context) (int, error) { return 0, errors.New("db down") }
	if err := r.SendNow(context.Background()); err != nil || len(m.sent) != 3 {
		t.Fatalf("err=%v sent=%d", err, len(m.sent))
	}
	if !strings.Contains(m.sent[2].Text, "Share links created: 1\nShare links stored: unavailable\n") || strings.Contains(m.sent[2].Text, "db down") {
		t.Errorf("body = %s", m.sent[2].Text)
	}
}

// ---- app token rotation (T10 of odd/tasks/launch-fixes.md) ----

func TestFormatShowsTheShareOfEachAppToken(t *testing.T) {
	now := time.Date(2026, 12, 22, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	c.SetAppTokenCount(2)
	for i := 0; i < 97; i++ {
		c.AppTokenAccepted(1)
	}
	for i := 0; i < 3; i++ {
		c.AppTokenAccepted(2)
	}
	_, body := errsummary.Format(c.SnapshotAndReset(), "v", now, now.Add(-time.Hour))
	want := "\nApp token use (accepted requests)\n  App token 1: 97 % (97)\n  App token 2: 3 % (3)\n"
	if !strings.Contains(body, want) {
		t.Errorf("body = %s", body)
	}
}

func TestFormatShowsAnUnusedTokenAndAQuietDay(t *testing.T) {
	now := time.Date(2026, 12, 22, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	c.SetAppTokenCount(2)
	c.AppTokenAccepted(1)
	_, body := errsummary.Format(c.SnapshotAndReset(), "v", now, now.Add(-time.Hour))
	if !strings.Contains(body, "  App token 1: 100 % (1)\n  App token 2: 0 % (0)\n") {
		t.Errorf("unused token: %s", body)
	}
	c.SetAppTokenCount(2) // the count survives the reset
	_, body = errsummary.Format(c.SnapshotAndReset(), "v", now, now.Add(-time.Hour))
	if !strings.Contains(body, "  App token 1: 0 % (0)\n  App token 2: 0 % (0)\n") {
		t.Errorf("quiet day: %s", body)
	}
}

func TestFormatSaysNothingNewForOneOrNoToken(t *testing.T) {
	now := time.Date(2026, 12, 22, 7, 0, 0, 0, time.UTC)
	for _, n := range []int{0, 1} {
		c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
		c.SetAppTokenCount(n)
		if n == 1 {
			c.AppTokenAccepted(1)
		}
		_, body := errsummary.Format(c.SnapshotAndReset(), "v", now, now.Add(-time.Hour))
		if strings.Contains(body, "App token") {
			t.Errorf("%d token(s): body mentions the token: %s", n, body)
		}
	}
}

func TestAppTokenUseIsMergedAndTheCountSurvivesReset(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	c.SetAppTokenCount(2)
	c.AppTokenAccepted(1)
	c.AppTokenAccepted(2)
	old := c.SnapshotAndReset()
	c.AppTokenAccepted(2)
	c.Merge(old)
	s := c.SnapshotAndReset()
	if s.AppTokenCount != 2 || s.AppTokenUse[1] != 1 || s.AppTokenUse[2] != 2 {
		t.Errorf("count = %d, use = %v", s.AppTokenCount, s.AppTokenUse)
	}
}
