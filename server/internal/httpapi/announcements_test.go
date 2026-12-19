package httpapi_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

// countingAnnouncements counts the reads the handler makes and can fail them.
type countingAnnouncements struct {
	store.AnnouncementStore
	mu    sync.Mutex
	reads int
	err   error
	last  store.AnnouncementQuery
	lastT time.Time
}

func (c *countingAnnouncements) ListCurrentAnnouncements(ctx context.Context, now time.Time, q store.AnnouncementQuery) ([]store.Announcement, error) {
	c.mu.Lock()
	c.reads++
	c.last, c.lastT = q, now
	err := c.err
	c.mu.Unlock()
	if err != nil {
		return nil, err
	}
	return c.AnnouncementStore.ListCurrentAnnouncements(ctx, now, q)
}

func (c *countingAnnouncements) count() int { c.mu.Lock(); defer c.mu.Unlock(); return c.reads }
func (c *countingAnnouncements) setErr(err error) {
	c.mu.Lock()
	c.err = err
	c.mu.Unlock()
}

func newAnnStore(t *testing.T, list ...store.Announcement) *countingAnnouncements {
	t.Helper()
	f := storetest.NewFake()
	for _, a := range list {
		if err := f.CreateAnnouncement(context.Background(), a, t0); err != nil {
			t.Fatal(err)
		}
	}
	return &countingAnnouncements{AnnouncementStore: f}
}

func newAnnHandler(s store.AnnouncementStore, clock *testClock, opts ...httpapi.Option) http.Handler {
	all := append([]httpapi.Option{httpapi.WithAnnouncements(s), httpapi.WithClock(clock.now), httpapi.WithRateLimit(1000, time.Minute)}, opts...)
	return httpapi.NewHandler(all...)
}

func annOf(id string) store.Announcement {
	return store.Announcement{
		ID: id, Kind: "maintenance", StartsAt: t0.Add(-time.Hour), EndsAt: t0.Add(time.Hour),
		Texts: store.Texts{EN: store.Text{Title: "Maintenance " + id, Body: "English body " + id}},
	}
}

func decodeAnn(t *testing.T, rec *httptest.ResponseRecorder) []map[string]any {
	t.Helper()
	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	var b struct {
		Announcements []map[string]any `json:"announcements"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &b); err != nil {
		t.Fatal(err)
	}
	return b.Announcements
}

func TestAnnouncementsResponseShape(t *testing.T) {
	a := annOf("outage-1")
	a.Kind, a.Critical = "outage", true
	a.Link = ptrOf("https://status.example.com/")
	a.Texts.CA = &store.Text{Title: "Interrupció", Body: "Cos en català"}
	// Fields only used to choose who sees it are not part of the answer.
	a.Platforms, a.Languages, a.MinBuild = []string{"ios"}, []string{"ca", "en"}, ptrOf(18)
	h := newAnnHandler(newAnnStore(t, a), &testClock{t: t0})
	rec := do(h, "/v1/announcements?platform=ios&build=20&lang=ca", "")
	if rec.Code != 200 || rec.Header().Get("Content-Type") != "application/json" {
		t.Fatalf("status = %d type = %q", rec.Code, rec.Header().Get("Content-Type"))
	}
	want := `{"announcements":[{"id":"outage-1","kind":"outage","critical":true,"title":"Interrupció","body":"Cos en català","link":"https://status.example.com/","startsAt":"2026-11-20T11:00:00Z","endsAt":"2026-11-20T13:00:00Z"}]}`
	if got := strings.TrimSpace(rec.Body.String()); got != want {
		t.Errorf("body:\n got %s\nwant %s", got, want)
	}
}

func ptrOf[T any](v T) *T { return &v }

func TestAnnouncementsTextFallsBackToEnglish(t *testing.T) {
	a := annOf("a")
	a.Texts.ES = &store.Text{Title: "Mantenimiento", Body: "Cuerpo"}
	h := newAnnHandler(newAnnStore(t, a), &testClock{t: t0})
	for target, want := range map[string]string{
		"/v1/announcements?lang=es": "Mantenimiento",
		"/v1/announcements?lang=ca": "Maintenance a", // no Catalan text
		"/v1/announcements?lang=fr": "Maintenance a",
		"/v1/announcements":         "Maintenance a",
		"/v1/announcements?lang=ES": "Mantenimiento", // case-insensitive like the other lang parameters
		"/v1/announcements?lang=":   "Maintenance a", // empty = absent, as in /v1/discover/home
	} {
		got := decodeAnn(t, do(h, target, ""))
		if len(got) != 1 || got[0]["title"] != want {
			t.Errorf("%s: %v, want title %q", target, got, want)
		}
		if got[0]["link"] != nil {
			t.Errorf("%s: link = %v, want null", target, got[0]["link"])
		}
	}
}

func TestAnnouncementsPassTheFiltersAndTheServerClockToTheStore(t *testing.T) {
	s := newAnnStore(t)
	h := newAnnHandler(s, &testClock{t: t0})
	do(h, "/v1/announcements?platform=Android&build=21&lang=CA", "")
	if s.last != (store.AnnouncementQuery{Platform: "android", Build: 21, Lang: "ca"}) || !s.lastT.Equal(t0) {
		t.Errorf("query = %+v at %v", s.last, s.lastT)
	}
	do(h, "/v1/announcements", "")
	if s.last != (store.AnnouncementQuery{}) {
		t.Errorf("without parameters the query = %+v", s.last)
	}
}

func TestAnnouncementsFiltersEndToEnd(t *testing.T) {
	old, ios, late := annOf("old"), annOf("ios-only"), annOf("future")
	old.StartsAt, old.EndsAt = t0.Add(-3*time.Hour), t0.Add(-2*time.Hour)
	ios.Platforms, ios.MaxBuild = []string{"ios"}, ptrOf(17)
	late.StartsAt, late.EndsAt = t0.Add(time.Hour), t0.Add(2*time.Hour)
	h := newAnnHandler(newAnnStore(t, old, ios, late, annOf("all")), &testClock{t: t0})
	idsOf := func(target string) []string {
		var out []string
		for _, a := range decodeAnn(t, do(h, target, "")) {
			out = append(out, a["id"].(string))
		}
		return out
	}
	if got := idsOf("/v1/announcements?platform=ios&build=17"); strings.Join(got, ",") != "ios-only,all" && strings.Join(got, ",") != "all,ios-only" {
		t.Errorf("ios 17: %v", got)
	}
	if got := idsOf("/v1/announcements?platform=ios&build=18"); strings.Join(got, ",") != "all" {
		t.Errorf("ios 18: %v", got)
	}
	if got := idsOf("/v1/announcements?platform=android&build=17"); strings.Join(got, ",") != "all" {
		t.Errorf("android 17: %v", got)
	}
}

func TestAnnouncementsEmptyIsEmptyArray(t *testing.T) {
	h := newAnnHandler(newAnnStore(t), &testClock{t: t0})
	rec := do(h, "/v1/announcements", "")
	if got := strings.TrimSpace(rec.Body.String()); rec.Code != 200 || got != `{"announcements":[]}` {
		t.Errorf("status = %d body = %s", rec.Code, got)
	}
}

func TestAnnouncementsValidation(t *testing.T) {
	s := newAnnStore(t)
	h := newAnnHandler(s, &testClock{t: t0})
	for _, target := range []string{
		"/v1/announcements?platform=web",
		"/v1/announcements?platform=",
		"/v1/announcements?platform=ios&platform=android",
		"/v1/announcements?build=abc",
		"/v1/announcements?build=",
		"/v1/announcements?build=0",
		"/v1/announcements?build=-1",
		"/v1/announcements?build=1.5",
		"/v1/announcements?build=2147483648",
		"/v1/announcements?build=1&build=2",
		"/v1/announcements?lang=english",
		"/v1/announcements?lang=e",
		"/v1/announcements?lang=en&lang=es",
		"/v1/announcements?x=%zz",
	} {
		rec := do(h, target, "")
		if rec.Code != 400 || errorCode(t, rec) != "invalid_request" {
			t.Errorf("%s: status = %d body = %s", target, rec.Code, rec.Body)
		}
	}
	if s.count() != 0 {
		t.Errorf("a rejected request read the store %d times", s.count())
	}
	for _, p := range []string{"ios", "android", "macos", "windows", "linux"} {
		if rec := do(h, "/v1/announcements?platform="+p+"&build=2147483647&lang=ca", ""); rec.Code != 200 {
			t.Errorf("platform %s: status = %d", p, rec.Code)
		}
	}
}

func TestAnnouncementsWithoutAStoreAre503(t *testing.T) {
	rec := do(httpapi.NewHandler(), "/v1/announcements", "")
	if rec.Code != 503 || errorCode(t, rec) != "announcements_unavailable" {
		t.Errorf("status = %d body = %s", rec.Code, rec.Body)
	}
}

func TestAnnouncementsStoreFailureIs503AndLogsNoQueryValues(t *testing.T) {
	s := newAnnStore(t)
	s.setErr(errors.New("connection refused to db.internal"))
	logger, logs := newSyncLogger()
	h := newAnnHandler(s, &testClock{t: t0}, httpapi.WithLogger(logger))
	rec := do(h, "/v1/announcements?platform=ios&build=424242&lang=ca", "")
	if rec.Code != 503 || errorCode(t, rec) != "announcements_unavailable" || strings.Contains(rec.Body.String(), "db.internal") {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
	eventually(t, "failure log", func() bool { return logs.count("announcements upstream failed") == 1 })
	if all := logs.String(); strings.Contains(all, "424242") || strings.Contains(all, "ios") || strings.Contains(all, "db.internal") {
		t.Errorf("log holds request or error details: %s", all)
	}
	s.setErr(nil)
	if rec := do(h, "/v1/announcements?platform=ios&build=424242&lang=ca", ""); rec.Code != 200 {
		t.Errorf("after recovery: %d (a failure was cached)", rec.Code)
	}
}

func TestAnnouncementsAreCachedForAMinute(t *testing.T) {
	s := newAnnStore(t, annOf("a"))
	clock := &testClock{t: t0}
	h := newAnnHandler(s, clock)
	const target = "/v1/announcements?platform=ios&build=20&lang=en"
	do(h, target, "")
	do(h, target, "")
	if s.count() != 1 {
		t.Fatalf("reads = %d, want 1 (cached)", s.count())
	}
	do(h, "/v1/announcements?platform=ios&build=21&lang=en", "")
	if s.count() != 2 {
		t.Errorf("another build must not share the entry: reads = %d", s.count())
	}
	clock.advance(59 * time.Second)
	do(h, target, "")
	if s.count() != 2 {
		t.Errorf("reads = %d before the minute is over", s.count())
	}

	// Published after the entry was cached: shown within the minute.
	if err := s.AnnouncementStore.CreateAnnouncement(context.Background(), annOf("b"), clock.now()); err != nil {
		t.Fatal(err)
	}
	clock.advance(2 * time.Second)
	rec := do(h, target, "") // expired, store healthy: read again before answering
	if rec.Header().Get("X-Cache") != "" || s.count() != 3 || len(decodeAnn(t, rec)) != 2 {
		t.Errorf("X-Cache = %q reads = %d body = %s", rec.Header().Get("X-Cache"), s.count(), rec.Body)
	}
}

func TestAnnouncementsServeAnExpiredAnswerWhenTheStoreFails(t *testing.T) {
	s := newAnnStore(t, annOf("a"))
	clock := &testClock{t: t0}
	h := newAnnHandler(s, clock)
	do(h, "/v1/announcements", "")
	clock.advance(2 * time.Minute)
	s.setErr(errors.New("down"))
	rec := do(h, "/v1/announcements", "")
	if rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" || len(decodeAnn(t, rec)) != 1 {
		t.Errorf("status = %d X-Cache = %q body = %s", rec.Code, rec.Header().Get("X-Cache"), rec.Body)
	}
}

func TestAnnouncementsNeedTheAppTokenAndAreRateLimited(t *testing.T) {
	clock := &testClock{t: t0}
	h := httpapi.NewHandler(httpapi.WithAnnouncements(newAnnStore(t)), httpapi.WithAppToken("tok"), httpapi.WithClock(clock.now), httpapi.WithRateLimit(2, time.Minute))
	if rec := do(h, "/v1/announcements", ""); rec.Code != 401 {
		t.Errorf("without the token: %d", rec.Code)
	}
	hdr := map[string]string{"X-App-Token": "tok"}
	for i := 0; i < 2; i++ {
		if rec := doWith(h, "/v1/announcements", "", hdr); rec.Code != 200 {
			t.Fatalf("request %d: %d", i, rec.Code)
		}
	}
	if rec := doWith(h, "/v1/announcements", "", hdr); rec.Code != 429 || rec.Header().Get("Retry-After") == "" {
		t.Errorf("over the limit: %d", rec.Code)
	}
}

// S1/S5: a notice never outlives its validity, however the cache got it, and
// with the store down a stale snapshot is only a short grace, never critical.
func TestCriticalAnnouncementsDoNotOutliveTheirValidity(t *testing.T) {
	critical := func(id string, ends time.Duration) store.Announcement {
		a := annOf(id)
		a.Kind, a.Critical, a.EndsAt = "update", true, t0.Add(ends)
		return a
	}
	listed := func(rec *httptest.ResponseRecorder) []string {
		var out []string
		for _, a := range decodeAnn(t, rec) {
			out = append(out, a["id"].(string))
		}
		return out
	}
	t.Run("at the end a fresh cache hit no longer returns it", func(t *testing.T) {
		clock := &testClock{t: t0}
		h := newAnnHandler(newAnnStore(t, critical("c", 30*time.Second)), clock)
		if got := listed(do(h, "/v1/announcements", "")); len(got) != 1 {
			t.Fatalf("before the end: %v", got)
		}
		clock.advance(29 * time.Second)
		if got := listed(do(h, "/v1/announcements", "")); len(got) != 1 {
			t.Fatalf("one second before the end: %v", got)
		}
		clock.advance(time.Second) // exactly ends_at, still inside the cache TTL
		rec := do(h, "/v1/announcements", "")
		if got := listed(rec); len(got) != 0 || strings.TrimSpace(rec.Body.String()) != `{"announcements":[]}` {
			t.Errorf("at ends_at: %s", rec.Body)
		}
	})
	t.Run("expired during an outage: not served, then 503 past the cap", func(t *testing.T) {
		s := newAnnStore(t, critical("c", 10*time.Minute), annOf("n"))
		clock := &testClock{t: t0}
		h := newAnnHandler(s, clock)
		do(h, "/v1/announcements", "")
		s.setErr(errors.New("down"))
		clock.advance(2 * time.Hour)
		rec := do(h, "/v1/announcements", "")
		if rec.Code != 503 || errorCode(t, rec) != "announcements_unavailable" || strings.Contains(rec.Body.String(), `"c"`) {
			t.Errorf("two hours into the outage: %d %s", rec.Code, rec.Body)
		}
	})
	t.Run("deleted during an outage: never served two hours later", func(t *testing.T) {
		s := newAnnStore(t, critical("c", time.Hour))
		clock := &testClock{t: t0}
		h := newAnnHandler(s, clock)
		do(h, "/v1/announcements", "")
		if err := s.AnnouncementStore.DeleteAnnouncement(context.Background(), "c"); err != nil {
			t.Fatal(err)
		}
		s.setErr(errors.New("down"))
		clock.advance(2 * time.Hour)
		rec := do(h, "/v1/announcements", "")
		if strings.Contains(rec.Body.String(), `"c"`) || (rec.Code != 503 && len(listed(rec)) != 0) {
			t.Errorf("%d %s", rec.Code, rec.Body)
		}
	})
	t.Run("a stale snapshot inside the cap drops the critical ones and the ended ones", func(t *testing.T) {
		short := annOf("short")
		short.EndsAt = t0.Add(70 * time.Second)
		s := newAnnStore(t, critical("c", time.Hour), annOf("n"), short)
		clock := &testClock{t: t0}
		h := newAnnHandler(s, clock)
		do(h, "/v1/announcements", "")
		s.setErr(errors.New("down"))
		clock.advance(90 * time.Second) // past the 1-minute TTL, inside the cap; "short" has ended
		rec := do(h, "/v1/announcements", "")
		if got := listed(rec); rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" || strings.Join(got, ",") != "n" {
			t.Errorf("%d %q %s", rec.Code, rec.Header().Get("X-Cache"), rec.Body)
		}
	})
	t.Run("the cap is about three minutes past the TTL", func(t *testing.T) {
		s := newAnnStore(t, annOf("n"))
		clock := &testClock{t: t0}
		h := newAnnHandler(s, clock)
		do(h, "/v1/announcements", "")
		s.setErr(errors.New("down"))
		clock.advance(3 * time.Minute)
		if rec := do(h, "/v1/announcements", ""); rec.Code != 200 {
			t.Errorf("at 3 minutes: %d", rec.Code)
		}
		clock.advance(2 * time.Minute)
		if rec := do(h, "/v1/announcements", ""); rec.Code != 503 {
			t.Errorf("at 5 minutes: %d", rec.Code)
		}
	})
}

// A write by the backoffice invalidates this process's cache so the change
// shows at once; without it the answer is kept for the TTL.
func TestAnnouncementsInvalidatorDropsTheCache(t *testing.T) {
	s := newAnnStore(t, annOf("a"))
	inv := &httpapi.AnnouncementsInvalidator{}
	h := newAnnHandler(s, &testClock{t: t0}, httpapi.WithAnnouncementsInvalidator(inv))
	if got := decodeAnn(t, do(h, "/v1/announcements", "")); len(got) != 1 {
		t.Fatalf("first read: %v", got)
	}
	if err := s.CreateAnnouncement(context.Background(), annOf("b"), t0); err != nil {
		t.Fatal(err)
	}
	if got := decodeAnn(t, do(h, "/v1/announcements", "")); len(got) != 1 || s.count() != 1 {
		t.Fatalf("before invalidation the cache answers: %v, %d reads", got, s.count())
	}
	inv.Invalidate()
	if got := decodeAnn(t, do(h, "/v1/announcements", "")); len(got) != 2 || s.count() != 2 {
		t.Fatalf("after invalidation: %v, %d reads", got, s.count())
	}
}

func TestAnnouncementsInvalidatorWithoutHandlerIsHarmless(t *testing.T) {
	(&httpapi.AnnouncementsInvalidator{}).Invalidate()
}

// gatedAnnouncements holds a read until released, to invalidate while it runs.
type gatedAnnouncements struct {
	store.AnnouncementStore
	started chan struct{}
	release chan struct{}
	once    sync.Once
}

func (g *gatedAnnouncements) ListCurrentAnnouncements(ctx context.Context, now time.Time, q store.AnnouncementQuery) ([]store.Announcement, error) {
	list, err := g.AnnouncementStore.ListCurrentAnnouncements(ctx, now, q) // the snapshot before the write
	first := false
	g.once.Do(func() { first = true })
	if first {
		close(g.started)
		<-g.release
	}
	return list, err
}

// A read that began before the write must not put its old answer in the cache
// after the invalidation.
func TestAnnouncementsInvalidatorDiscardsAReadInFlight(t *testing.T) {
	base := newAnnStore(t, annOf("a"))
	g := &gatedAnnouncements{AnnouncementStore: base, started: make(chan struct{}), release: make(chan struct{})}
	inv := &httpapi.AnnouncementsInvalidator{}
	h := newAnnHandler(g, &testClock{t: t0}, httpapi.WithAnnouncementsInvalidator(inv))
	done := make(chan []map[string]any)
	go func() { done <- decodeAnn(t, do(h, "/v1/announcements", "")) }()
	<-g.started
	if err := base.CreateAnnouncement(context.Background(), annOf("b"), t0); err != nil {
		t.Fatal(err)
	}
	inv.Invalidate()
	close(g.release)
	<-done
	if got := decodeAnn(t, do(h, "/v1/announcements", "")); len(got) != 2 {
		t.Fatalf("the old snapshot was cached: %v", got)
	}
}

// A healthy store never loses a notice to cache age: stale answers and 503 are
// only for a failing read.
func TestAnnouncementsHealthyStoreNeverLosesNoticesToCacheAge(t *testing.T) {
	critical := annOf("c")
	critical.Kind, critical.Critical, critical.EndsAt = "update", true, t0.Add(48*time.Hour)
	ids := func(rec *httptest.ResponseRecorder) string {
		var out []string
		for _, a := range decodeAnn(t, rec) {
			out = append(out, a["id"].(string))
		}
		return strings.Join(out, ",")
	}
	n := annOf("n")
	n.EndsAt = t0.Add(48 * time.Hour)
	for _, idle := range []time.Duration{2 * time.Minute, 10 * time.Minute, 2 * time.Hour} {
		t.Run(idle.String(), func(t *testing.T) {
			s := newAnnStore(t, critical, n)
			clock := &testClock{t: t0}
			h := newAnnHandler(s, clock)
			do(h, "/v1/announcements", "")
			clock.advance(idle)
			rec := do(h, "/v1/announcements", "")
			if rec.Code != 200 || rec.Header().Get("X-Cache") != "" || ids(rec) != "c,n" {
				t.Errorf("after %v idle: %d X-Cache=%q %s", idle, rec.Code, rec.Header().Get("X-Cache"), rec.Body)
			}
		})
	}
}
