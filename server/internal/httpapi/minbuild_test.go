package httpapi_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/podcastindex"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

// minStore counts the calls the gate makes and can fail them.
type minStore struct {
	store.MinBuildStore
	mu                sync.Mutex
	reads, raises     int
	readErr, raiseErr error
	// holdRead / holdRaise, when set, make the call signal on started and wait
	// for release before returning (a read returns what it saw before waiting).
	holdRead, holdRaise *hold
}

type hold struct {
	started chan struct{}
	release chan struct{}
}

func newHold() *hold { return &hold{started: make(chan struct{}, 4), release: make(chan struct{})} }

func (h *hold) wait() {
	h.started <- struct{}{}
	<-h.release
}

func (m *minStore) BuildLimits(ctx context.Context) (map[string]store.BuildLimit, error) {
	m.mu.Lock()
	m.reads++
	err := m.readErr
	hd := m.holdRead
	m.holdRead = nil // only the first read is held
	m.mu.Unlock()
	if err != nil {
		return nil, err
	}
	limits, err := m.MinBuildStore.BuildLimits(ctx)
	if hd != nil {
		hd.wait()
	}
	return limits, err
}

func (m *minStore) RaiseHighestBuild(ctx context.Context, platform string, build int, now time.Time) error {
	m.mu.Lock()
	m.raises++
	err := m.raiseErr
	hd := m.holdRaise
	m.mu.Unlock()
	if hd != nil {
		hd.wait()
	}
	if err != nil {
		return err
	}
	return m.MinBuildStore.RaiseHighestBuild(ctx, platform, build, now)
}

func (m *minStore) counts() (reads, raises int) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.reads, m.raises
}

func (m *minStore) fail(read, raise error) {
	m.mu.Lock()
	m.readErr, m.raiseErr = read, raise
	m.mu.Unlock()
}

type minEnv struct {
	t        *testing.T
	h        http.Handler
	st       *minStore
	clock    *testClock
	searcher *fakeSearcher
	inv      *httpapi.MinBuildInvalidator
}

// newMinEnv builds a handler with the minimum build gate, the announcements,
// a search backend and the account routes, with the given minimums set (each
// needs a seen build at least as high, which the helper records).
func newMinEnv(t *testing.T, mins map[string]int, opts ...httpapi.Option) *minEnv {
	t.Helper()
	fake := storetest.NewFake()
	for p, n := range mins {
		if err := fake.RaiseHighestBuild(context.Background(), p, n+100, t0); err != nil {
			t.Fatal(err)
		}
		if err := fake.SetMinBuild(context.Background(), p, n, t0); err != nil {
			t.Fatal(err)
		}
	}
	e := &minEnv{t: t, st: &minStore{MinBuildStore: fake}, clock: &testClock{t: t0},
		searcher: &fakeSearcher{results: []podcastindex.Podcast{}}, inv: &httpapi.MinBuildInvalidator{}}
	all := append([]httpapi.Option{
		httpapi.WithMinBuild(e.st), httpapi.WithMinBuildInvalidator(e.inv), httpapi.WithClock(e.clock.now),
		httpapi.WithRateLimit(1000, time.Minute), httpapi.WithSearcher(e.searcher),
		httpapi.WithAnnouncements(fake), httpapi.WithStore(fake),
	}, opts...)
	e.h = httpapi.NewHandler(all...)
	return e
}

func (e *minEnv) get(path string, hdr ...string) *httptest.ResponseRecorder {
	return e.send(http.MethodGet, path, hdr...)
}

func (e *minEnv) send(method, path string, hdr ...string) *httptest.ResponseRecorder {
	e.t.Helper()
	r := httptest.NewRequest(method, path, strings.NewReader(`{}`))
	for i := 0; i+1 < len(hdr); i += 2 {
		r.Header.Add(hdr[i], hdr[i+1])
	}
	rec := httptest.NewRecorder()
	e.h.ServeHTTP(rec, r)
	return rec
}

func build(platform, n string) []string {
	return []string{"X-App-Platform", platform, "X-App-Build", n}
}

func wantUpgrade(t *testing.T, what string, rec *httptest.ResponseRecorder) {
	t.Helper()
	if rec.Code != http.StatusUpgradeRequired {
		t.Errorf("%s: status %d, want 426 (%s)", what, rec.Code, rec.Body)
		return
	}
	if ct := rec.Header().Get("Content-Type"); ct != "application/json" {
		t.Errorf("%s: Content-Type = %q", what, ct)
	}
	var body struct {
		Error struct{ Code, Message string }
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil || body.Error.Code != "upgrade_required" || body.Error.Message == "" {
		t.Errorf("%s: body = %q, want the error envelope with code upgrade_required and a message", what, rec.Body)
	}
}

func wantNot426(t *testing.T, what string, rec *httptest.ResponseRecorder) {
	t.Helper()
	if rec.Code == http.StatusUpgradeRequired {
		t.Errorf("%s: answered 426: %s", what, rec.Body)
	}
}

func TestBelowTheMinimumBuildEveryV1RouteAnswers426(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20})
	h := build("ios", "19")
	for name, rec := range map[string]*httptest.ResponseRecorder{
		"search":        e.get("/v1/search/podcasts?q=x", h...),
		"announcements": e.get("/v1/announcements", h...),
		"sync":          e.send("POST", "/v1/sync", h...),
		"auth code":     e.send("POST", "/v1/auth/code", h...),
		"unknown route": e.get("/v1/nothing", h...),
		"dot segments":  e.get("/x/../v1/search/podcasts?q=x", h...),
	} {
		wantUpgrade(t, name, rec)
	}
	if e.searcher.calls.Load() != 0 {
		t.Error("a refused request reached the search backend")
	}
}

func TestEqualOrAboveTheMinimumBuildIsServed(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20})
	for _, n := range []string{"20", "21", "2147483647"} {
		if rec := e.get("/v1/search/podcasts?q=x", build("ios", n)...); rec.Code != 200 {
			t.Errorf("build %s: status %d, want 200 (%s)", n, rec.Code, rec.Body)
		}
	}
}

func TestMissingOrInvalidBuildHeadersAreAllowed(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20, "android": 20})
	for name, hdr := range map[string][]string{
		"none":                   nil,
		"only the platform":      {"X-App-Platform", "ios"},
		"only the build":         {"X-App-Build", "1"},
		"unknown platform":       build("web", "1"),
		"empty platform":         build("", "1"),
		"upper-case platform":    build("IOS", "1"),
		"empty build":            build("ios", ""),
		"text build":             build("ios", "abc"),
		"negative build":         build("ios", "-5"),
		"zero build":             build("ios", "0"),
		"plus sign":              build("ios", "+5"),
		"decimal":                build("ios", "5.0"),
		"exponent":               build("ios", "1e1"),
		"hex":                    build("ios", "0x5"),
		"build over the maximum": build("ios", "2147483648"),
		"huge build":             build("ios", "99999999999999999999"),
		"build with a suffix":    build("ios", "5 beta"),
		"repeated platform":      {"X-App-Platform", "ios", "X-App-Platform", "ios", "X-App-Build", "1"},
		"repeated build":         {"X-App-Platform", "ios", "X-App-Build", "1", "X-App-Build", "2"},
	} {
		wantNot426(t, name, e.get("/v1/search/podcasts?q=x", hdr...))
	}
}

func TestAnotherPlatformsMinimumDoesNotApply(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20})
	for _, p := range []string{"android", "macos", "windows", "linux"} {
		if rec := e.get("/v1/search/podcasts?q=x", build(p, "1")...); rec.Code != 200 {
			t.Errorf("%s build 1: status %d, want 200", p, rec.Code)
		}
	}
	wantUpgrade(t, "ios", e.get("/v1/search/podcasts?q=x", build("ios", "1")...))
}

func TestHealthIsNeverRefused(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20})
	if rec := e.get("/health", build("ios", "1")...); rec.Code != 200 {
		t.Errorf("/health: status %d, want 200", rec.Code)
	}
}

func TestWithoutAStoreNothingIsRefused(t *testing.T) {
	searcher := &fakeSearcher{results: []podcastindex.Podcast{}}
	h := httpapi.NewHandler(httpapi.WithSearcher(searcher), httpapi.WithRateLimit(1000, time.Minute))
	if rec := do2(h, "/v1/search/podcasts?q=x", build("ios", "1")); rec.Code != 200 {
		t.Errorf("status %d, want 200", rec.Code)
	}
}

func do2(h http.Handler, path string, hdr []string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(http.MethodGet, path, nil)
	for i := 0; i+1 < len(hdr); i += 2 {
		r.Header.Add(hdr[i], hdr[i+1])
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, r)
	return rec
}

func TestMinimumsComeFromAMinuteCache(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20})
	for i := 0; i < 5; i++ {
		wantUpgrade(t, "cached", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	}
	if reads, _ := e.st.counts(); reads != 1 {
		t.Fatalf("store reads = %d, want 1 for five requests", reads)
	}
	// The maintainer lowers the minimum behind the cache's back: it shows within a minute.
	if err := e.st.MinBuildStore.SetMinBuild(context.Background(), "ios", 0, t0); err != nil {
		t.Fatal(err)
	}
	e.clock.advance(59 * time.Second)
	wantUpgrade(t, "before the minute", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	e.clock.advance(2 * time.Second)
	wantNot426(t, "after the minute", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	if reads, _ := e.st.counts(); reads != 2 {
		t.Errorf("store reads = %d, want 2", reads)
	}
}

func TestInvalidateShowsABackofficeChangeAtOnce(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20})
	wantUpgrade(t, "before", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	if err := e.st.MinBuildStore.SetMinBuild(context.Background(), "ios", 0, t0); err != nil {
		t.Fatal(err)
	}
	e.inv.Invalidate()
	wantNot426(t, "after removal", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	if err := e.st.MinBuildStore.SetMinBuild(context.Background(), "ios", 110, t0); err != nil {
		t.Fatal(err)
	}
	e.inv.Invalidate()
	wantUpgrade(t, "after raising", e.get("/v1/search/podcasts?q=x", build("ios", "50")...))
}

func TestInvalidateBeforeTheHandlerExistsDoesNothing(t *testing.T) {
	(&httpapi.MinBuildInvalidator{}).Invalidate()
}

func TestAStoreFailureNeverRefusesARequest(t *testing.T) {
	// Never loaded: allowed, and the store is not hammered.
	e := newMinEnv(t, map[string]int{"ios": 20})
	e.st.fail(errors.New("db down"), nil)
	for i := 0; i < 3; i++ {
		wantNot426(t, "never loaded", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	}
	if reads, _ := e.st.counts(); reads != 1 {
		t.Errorf("reads after failures = %d, want 1 (a failed attempt waits a minute too)", reads)
	}
	// The store comes back: the minimum applies from the next attempt.
	e.st.fail(nil, nil)
	e.clock.advance(time.Minute)
	wantUpgrade(t, "recovered", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	// Fails again after loading: the last known value stays.
	e.st.fail(errors.New("db down"), nil)
	e.clock.advance(time.Minute)
	wantUpgrade(t, "last known value", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	wantNot426(t, "last known value, above", e.get("/v1/search/podcasts?q=x", build("ios", "25")...))
}

func TestHighestSeenBuildIsRecordedOnlyUpward(t *testing.T) {
	e := newMinEnv(t, nil)
	seen := func(p string) int {
		t.Helper()
		m, err := e.st.MinBuildStore.BuildLimits(context.Background())
		if err != nil {
			t.Fatal(err)
		}
		return m[p].HighestSeen
	}
	e.get("/v1/search/podcasts?q=x", build("ios", "25")...)
	e.get("/v1/search/podcasts?q=x", build("ios", "25")...)
	e.get("/v1/search/podcasts?q=x", build("ios", "24")...)
	if got := seen("ios"); got != 25 {
		t.Errorf("highest seen = %d, want 25", got)
	}
	if _, raises := e.st.counts(); raises != 1 {
		t.Errorf("writes = %d, want 1 (only a higher build writes)", raises)
	}
	// At most one write a minute (an ascending-build flood cannot turn every
	// request into a database write).
	e.clock.advance(time.Minute)
	e.get("/v1/search/podcasts?q=x", build("ios", "30")...)
	e.clock.advance(time.Minute)
	e.get("/v1/search/podcasts?q=x", build("android", "7")...)
	if seen("ios") != 30 || seen("android") != 7 {
		t.Errorf("seen ios %d android %d, want 30 and 7", seen("ios"), seen("android"))
	}
	if _, raises := e.st.counts(); raises != 3 {
		t.Errorf("writes = %d, want 3", raises)
	}
	// Absent or invalid headers record nothing.
	e.get("/v1/search/podcasts?q=x")
	e.get("/v1/search/podcasts?q=x", build("web", "99")...)
	e.get("/v1/search/podcasts?q=x", build("ios", "abc")...)
	e.get("/v1/search/podcasts?q=x", build("linux", "-4")...)
	if _, raises := e.st.counts(); raises != 3 {
		t.Errorf("invalid headers caused writes: %d", raises)
	}
	if m, _ := e.st.MinBuildStore.BuildLimits(context.Background()); len(m) != 2 {
		t.Errorf("limits = %+v, want ios and android only", m)
	}
}

func TestAscendingBuildsWriteTheHighestAtMostOnceAMinute(t *testing.T) {
	e := newMinEnv(t, nil)
	for n := 1; n <= 50; n++ {
		e.get("/v1/search/podcasts?q=x", build("ios", strconv.Itoa(n))...)
	}
	if _, raises := e.st.counts(); raises != 1 {
		t.Fatalf("50 ascending builds within a minute: %d writes, want 1", raises)
	}
	e.clock.advance(time.Minute)
	e.get("/v1/search/podcasts?q=x", build("ios", "51")...)
	if _, raises := e.st.counts(); raises != 2 {
		t.Errorf("after a minute: %d writes, want 2", raises)
	}
	if m, _ := e.st.MinBuildStore.BuildLimits(context.Background()); m["ios"].HighestSeen != 51 {
		t.Errorf("highest seen = %d, want 51", m["ios"].HighestSeen)
	}
}

func TestAKnownHigherBuildFromTheStoreIsNotWrittenAgain(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20}) // helper records 120 as seen
	e.get("/v1/search/podcasts?q=x", build("ios", "100")...)
	if _, raises := e.st.counts(); raises != 0 {
		t.Errorf("writes = %d, want 0 for a build below the stored highest", raises)
	}
}

func TestAFailedWriteOfTheHighestBuildNeverRefusesAndRetriesLater(t *testing.T) {
	e := newMinEnv(t, nil)
	e.st.fail(nil, errors.New("db down"))
	for i := 0; i < 3; i++ {
		if rec := e.get("/v1/search/podcasts?q=x", build("ios", "25")...); rec.Code != 200 {
			t.Fatalf("status %d, want 200", rec.Code)
		}
	}
	if _, raises := e.st.counts(); raises != 1 {
		t.Errorf("writes while the store fails = %d, want 1 (retry after a minute)", raises)
	}
	e.st.fail(nil, nil)
	e.clock.advance(time.Minute + time.Second)
	e.get("/v1/search/podcasts?q=x", build("ios", "25")...)
	m, _ := e.st.MinBuildStore.BuildLimits(context.Background())
	if m["ios"].HighestSeen != 25 {
		t.Errorf("highest seen = %d, want 25 after the store came back", m["ios"].HighestSeen)
	}
}

func TestTheGateRunsAfterTheAppTokenAndBeforeRateLimiting(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20}, httpapi.WithAppToken("secret"), httpapi.WithRateLimit(1, time.Minute))
	// A wrong token is a 401 whatever the build, and records nothing.
	rec := e.get("/v1/search/podcasts?q=x", append(build("ios", "500"), "X-App-Token", "wrong")...)
	if rec.Code != 401 {
		t.Errorf("wrong token: status %d, want 401", rec.Code)
	}
	if _, raises := e.st.counts(); raises != 0 {
		t.Error("a request with a wrong token recorded a build")
	}
	// A refused build does not spend the rate limit: many 426, never 429.
	for i := 0; i < 5; i++ {
		wantUpgrade(t, "426 is not rate limited", e.get("/v1/search/podcasts?q=x", append(build("ios", "5"), "X-App-Token", "secret")...))
	}
	// An allowed build still gets the handlers (and their limit).
	if rec := e.get("/v1/search/podcasts?q=x", append(build("ios", "25"), "X-App-Token", "secret")...); rec.Code != 200 {
		t.Errorf("allowed build: status %d, want 200", rec.Code)
	}
}

func TestTheShareHostIsNeverRefused(t *testing.T) {
	// The share host has its own handler and no gate; only its routes under
	// /v1 on the API host are gated.
	e := newMinEnv(t, map[string]int{"ios": 20})
	h := httpapi.NewShareHandler(httpapi.WithShares(storetest.NewFake()), httpapi.WithClock(e.clock.now))
	rec := do2(h, "/nothing1", build("ios", "1"))
	if rec.Code == http.StatusUpgradeRequired {
		t.Error("the share host answered 426")
	}
}

func TestInvalidateDuringARefreshIsNotOverwrittenByTheOlderRead(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20})
	e.st.mu.Lock()
	e.st.holdRead = newHold()
	hd := e.st.holdRead
	e.st.mu.Unlock()
	done := make(chan struct{})
	go func() {
		defer close(done)
		e.get("/v1/search/podcasts?q=x", build("ios", "5")...)
	}()
	<-hd.started // the refresh has read minimum 20 and is still returning
	if err := e.st.MinBuildStore.SetMinBuild(context.Background(), "ios", 0, t0); err != nil {
		t.Fatal(err)
	}
	e.inv.Invalidate()
	close(hd.release)
	<-done
	wantNot426(t, "after the removal", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	if reads, _ := e.st.counts(); reads != 2 {
		t.Errorf("store reads = %d, want 2 (the stale refresh must not count as fresh)", reads)
	}
}

func TestAStoreFailureKeepsTheLastKnownMinimumsAndWithNoneNothingIsRefused(t *testing.T) {
	e := newMinEnv(t, map[string]int{"ios": 20})
	e.st.fail(errors.New("db down"), nil)
	wantNot426(t, "none known", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	e.st.fail(nil, nil)
	e.clock.advance(time.Minute)
	wantUpgrade(t, "loaded", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
	e.st.fail(errors.New("db down"), nil)
	e.clock.advance(time.Minute)
	wantUpgrade(t, "kept after a failed refresh", e.get("/v1/search/podcasts?q=x", build("ios", "5")...))
}

func TestHighestBuildWritesNeverOverlap(t *testing.T) {
	e := newMinEnv(t, nil)
	e.st.mu.Lock()
	e.st.holdRaise = newHold()
	hd := e.st.holdRaise
	e.st.mu.Unlock()
	done := make(chan struct{})
	go func() {
		defer close(done)
		e.get("/v1/search/podcasts?q=x", build("ios", "25")...)
	}()
	<-hd.started // first write is in flight (and stuck)
	e.clock.advance(5 * time.Minute)
	second := make(chan struct{})
	go func() {
		defer close(second)
		e.get("/v1/search/podcasts?q=x", build("ios", "30")...)
	}()
	select {
	case <-hd.started:
		t.Error("a second write started while the first was in flight")
		close(hd.release) // unblock both
		<-done
		<-second
		return
	case <-second: // served without a write
	case <-time.After(2 * time.Second):
		t.Fatal("the second request did not finish")
	}
	close(hd.release)
	<-done
	e.st.mu.Lock()
	e.st.holdRaise = nil
	e.st.mu.Unlock()
	e.get("/v1/search/podcasts?q=x", build("ios", "30")...)
	if m, _ := e.st.MinBuildStore.BuildLimits(context.Background()); m["ios"].HighestSeen != 30 {
		t.Errorf("highest seen = %d, want 30 once the first write ended", m["ios"].HighestSeen)
	}
}

func TestAHigherBuildSeenDuringTheCooldownIsWrittenLater(t *testing.T) {
	e := newMinEnv(t, nil)
	e.get("/v1/search/podcasts?q=x", build("ios", "25")...)
	e.clock.advance(10 * time.Second)
	e.get("/v1/search/podcasts?q=x", build("ios", "40")...) // cooling down: kept in memory
	if _, raises := e.st.counts(); raises != 1 {
		t.Fatalf("writes = %d, want 1 during the cooldown", raises)
	}
	e.clock.advance(time.Minute)
	e.get("/v1/search/podcasts?q=x", build("ios", "10")...) // any later request of the platform
	if m, _ := e.st.MinBuildStore.BuildLimits(context.Background()); m["ios"].HighestSeen != 40 {
		t.Errorf("highest seen = %d, want 40", m["ios"].HighestSeen)
	}
	if _, raises := e.st.counts(); raises != 2 {
		t.Errorf("writes = %d, want 2", raises)
	}
}

// A backoffice change while an older refresh is still in flight applies to the
// very next request: it reads the store itself, the older result is dropped.
func TestAChangeWhileAnOlderRefreshIsInFlightAppliesToTheNextRequest(t *testing.T) {
	hold1 := func(e *minEnv) (*hold, chan struct{}) {
		e.st.mu.Lock()
		e.st.holdRead = newHold()
		hd := e.st.holdRead
		e.st.mu.Unlock()
		done := make(chan struct{})
		go func() {
			defer close(done)
			e.get("/v1/search/podcasts?q=x", build("ios", "50")...)
		}()
		<-hd.started
		return hd, done
	}
	t.Run("removal", func(t *testing.T) {
		e := newMinEnv(t, map[string]int{"ios": 100})
		wantUpgrade(t, "primed", e.get("/v1/search/podcasts?q=x", build("ios", "50")...))
		e.clock.advance(time.Minute) // the next refresh is due
		hd, done := hold1(e)
		if err := e.st.MinBuildStore.SetMinBuild(context.Background(), "ios", 0, t0); err != nil {
			t.Fatal(err)
		}
		e.inv.Invalidate()
		wantNot426(t, "next request while the old refresh is held", e.get("/v1/search/podcasts?q=x", build("ios", "50")...))
		close(hd.release)
		<-done
		wantNot426(t, "after the old refresh returned", e.get("/v1/search/podcasts?q=x", build("ios", "50")...))
	})
	t.Run("raise", func(t *testing.T) {
		e := newMinEnv(t, nil)
		hd, done := hold1(e)
		if err := e.st.MinBuildStore.RaiseHighestBuild(context.Background(), "ios", 200, t0); err != nil {
			t.Fatal(err)
		}
		if err := e.st.MinBuildStore.SetMinBuild(context.Background(), "ios", 110, t0); err != nil {
			t.Fatal(err)
		}
		e.inv.Invalidate()
		wantUpgrade(t, "next request while the old refresh is held", e.get("/v1/search/podcasts?q=x", build("ios", "50")...))
		close(hd.release)
		<-done
		wantUpgrade(t, "after the old refresh returned", e.get("/v1/search/podcasts?q=x", build("ios", "50")...))
	})
}

func TestAnotherPlatformsWritesDoNotDelayAPendingBuild(t *testing.T) {
	e := newMinEnv(t, nil)
	e.get("/v1/search/podcasts?q=x", build("ios", "25")...)
	e.clock.advance(10 * time.Second)
	e.get("/v1/search/podcasts?q=x", build("ios", "40")...) // pending
	e.clock.advance(50 * time.Second)
	e.get("/v1/search/podcasts?q=x", build("android", "7")...) // android's own first write
	e.clock.advance(time.Second)
	e.get("/v1/search/podcasts?q=x", build("ios", "10")...)
	if m, _ := e.st.MinBuildStore.BuildLimits(context.Background()); m["ios"].HighestSeen != 40 {
		t.Errorf("ios highest seen = %d, want 40 within a minute of the request", m["ios"].HighestSeen)
	}
}
