package httpapi_test

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
)

const verifierAnnPath = "/v1/announcements"

func verifierAnnIDs(t *testing.T, r *httptest.ResponseRecorder, status int, cache, ids string) {
	t.Helper()
	var got []string
	if r.Code == 200 {
		for _, a := range decodeAnn(t, r) {
			got = append(got, a["id"].(string))
		}
	}
	if r.Code != status || r.Header().Get("X-Cache") != cache || strings.Join(got, ",") != ids || status == 503 && (errorCode(t, r) != "announcements_unavailable" || !strings.Contains(r.Body.String(), `"message":"announcements could not be read"`)) {
		t.Errorf("got %d %q %s; want %d %q ids=%q", r.Code, r.Header().Get("X-Cache"), r.Body, status, cache, ids)
	}
}

func verifierAnnPair(t *testing.T) *countingAnnouncements {
	c, n := annOf("critical"), annOf("regular")
	c.Critical, c.Kind, c.EndsAt, n.EndsAt = true, "update", t0.Add(48*time.Hour), t0.Add(48*time.Hour)
	return newAnnStore(t, c, n)
}

func TestVerifierAnnouncementIdleAndOutage(t *testing.T) {
	for _, idle := range []time.Duration{2 * time.Minute, 10 * time.Minute, 2 * time.Hour} {
		t.Run(idle.String(), func(t *testing.T) {
			st, clock := verifierAnnPair(t), &testClock{t: t0}
			h := newAnnHandler(st, clock)
			verifierAnnIDs(t, do(h, verifierAnnPath, ""), 200, "", "critical,regular")
			if err := st.CreateAnnouncement(context.Background(), annOf("published"), t0); err != nil {
				t.Fatal(err)
			}
			clock.advance(idle)
			want := "critical,published,regular"
			if idle >= time.Hour {
				want = "critical,regular"
			}
			verifierAnnIDs(t, do(h, verifierAnnPath, ""), 200, "", want)
			if st.count() != 2 {
				t.Errorf("reads=%d want 2", st.count())
			}
		})
	}
	t.Run("fail-recover-during-backoff", func(t *testing.T) {
		st, clock := verifierAnnPair(t), &testClock{t: t0}
		log, logs := newSyncLogger()
		h := newAnnHandler(st, clock, httpapi.WithLogger(log))
		do(h, verifierAnnPath, "")
		clock.advance(2 * time.Minute)
		st.setErr(errors.New("store offline"))
		verifierAnnIDs(t, do(h, verifierAnnPath, ""), 200, "stale", "regular")
		eventually(t, "failed refresh recorded", func() bool { return logs.count("announcements upstream failed") == 1 })
		st.setErr(nil)
		clock.advance(time.Second)
		verifierAnnIDs(t, do(h, verifierAnnPath, ""), 200, "", "critical,regular")
		if st.count() != 3 {
			t.Errorf("after recovery reads=%d want 3", st.count())
		}
		clock.advance(time.Minute)
		verifierAnnIDs(t, do(h, verifierAnnPath, ""), 200, "", "critical,regular")
	})
}

type verifierAnnStore struct {
	store.AnnouncementStore
	reads atomic.Int32
	read  func(int32, context.Context, time.Time, store.AnnouncementQuery) ([]store.Announcement, error)
}

func (s *verifierAnnStore) ListCurrentAnnouncements(ctx context.Context, now time.Time, q store.AnnouncementQuery) ([]store.Announcement, error) {
	return s.read(s.reads.Add(1), ctx, now, q)
}

type verifierAnnContext struct {
	context.Context
	once    sync.Once
	waiting chan struct{}
}

func (c *verifierAnnContext) Done() <-chan struct{} {
	c.once.Do(func() { close(c.waiting) })
	return c.Context.Done()
}

func verifierAnnRequest(h http.Handler, path string) (<-chan struct{}, <-chan *httptest.ResponseRecorder) {
	c := &verifierAnnContext{Context: context.Background(), waiting: make(chan struct{})}
	result := make(chan *httptest.ResponseRecorder, 1)
	go func() {
		r := httptest.NewRecorder()
		h.ServeHTTP(r, httptest.NewRequest("GET", path, nil).WithContext(c))
		result <- r
	}()
	return c.waiting, result
}

func verifierAnnReceive[T any](t *testing.T, c <-chan T) T {
	t.Helper()
	select {
	case v := <-c:
		return v
	case <-time.After(2 * time.Second):
		t.Fatal("request or store gate did not complete")
		var zero T
		return zero
	}
}

func TestVerifierAnnouncementSameKey(t *testing.T) {
	for _, mode := range []struct {
		name       string
		idle       time.Duration
		fail       bool
		status     int
		cache, ids string
	}{
		{"healthy", 2 * time.Minute, false, 200, "", "critical,regular"},
		{"failed-in-cap", 2 * time.Minute, true, 200, "stale", "regular"},
		{"failed-past-cap", 5 * time.Minute, true, 503, "", ""},
	} {
		t.Run(mode.name, func(t *testing.T) {
			base, clock := verifierAnnPair(t), &testClock{t: t0}
			started, release := make(chan struct{}), make(chan struct{})
			var once sync.Once
			finish := func() { once.Do(func() { close(release) }) }
			defer finish()
			st := &verifierAnnStore{read: func(n int32, ctx context.Context, at time.Time, q store.AnnouncementQuery) ([]store.Announcement, error) {
				if n > 1 {
					if n == 2 {
						close(started)
					}
					<-release
					if mode.fail {
						return nil, errors.New("down")
					}
				}
				return base.ListCurrentAnnouncements(ctx, at, q)
			}}
			h := newAnnHandler(st, clock)
			do(h, verifierAnnPath, "")
			clock.advance(mode.idle)
			const count = 32
			var pending []<-chan *httptest.ResponseRecorder
			for i := 0; i < count; i++ {
				waiting, done := verifierAnnRequest(h, verifierAnnPath)
				select {
				case <-waiting:
					pending = append(pending, done)
				case r := <-done:
					if i == 0 {
						t.Logf("first response before refresh completion: %d %q", r.Code, r.Header().Get("X-Cache"))
					}
					verifierAnnIDs(t, r, mode.status, mode.cache, mode.ids)
				case <-time.After(2 * time.Second):
					t.Fatal("request did not wait or return")
				}
			}
			verifierAnnReceive(t, started)
			finish()
			for _, done := range pending {
				verifierAnnIDs(t, verifierAnnReceive(t, done), mode.status, mode.cache, mode.ids)
			}
			t.Logf("%d callers, %d waited, %d fetches including warmup", count, len(pending), st.reads.Load())
			if st.reads.Load() != 2 {
				t.Errorf("reads=%d want 2", st.reads.Load())
			}
			if !mode.fail && len(pending) != count {
				t.Errorf("healthy expiry returned before its refresh for %d callers", count-len(pending))
			}
		})
	}
}

func TestVerifierAnnouncementGuard(t *testing.T) {
	for _, fail := range []bool{false, true} {
		t.Run(fmt.Sprintf("fail=%t", fail), func(t *testing.T) {
			const slots = 8
			base, clock := verifierAnnPair(t), &testClock{t: t0}
			started, release := make(chan struct{}, slots), make(chan struct{})
			var once sync.Once
			finish := func() { once.Do(func() { close(release) }) }
			defer finish()
			st := &verifierAnnStore{read: func(n int32, ctx context.Context, at time.Time, q store.AnnouncementQuery) ([]store.Announcement, error) {
				if n > 1 {
					select {
					case started <- struct{}{}:
					default:
					}
					<-release
					if fail {
						return nil, errors.New("down")
					}
				}
				return base.ListCurrentAnnouncements(ctx, at, q)
			}}
			h := newAnnHandler(st, clock)
			do(h, verifierAnnPath, "")
			idle := 2 * time.Minute
			if fail {
				idle = 5 * time.Minute
			}
			clock.advance(idle)
			var results []<-chan *httptest.ResponseRecorder
			for i := 0; i < slots; i++ {
				_, d := verifierAnnRequest(h, fmt.Sprintf("%s?build=%d", verifierAnnPath, 18+i))
				results = append(results, d)
			}
			for i := 0; i < slots; i++ {
				verifierAnnReceive(t, started)
			}
			_, ninth := verifierAnnRequest(h, verifierAnnPath)
			if fail {
				verifierAnnIDs(t, verifierAnnReceive(t, ninth), 503, "", "")
			} else {
				select {
				case r := <-ninth:
					verifierAnnIDs(t, r, 200, "", "critical,regular")
					ninth = nil
				case <-time.After(100 * time.Millisecond):
				}
			}
			if st.reads.Load() != 1+slots {
				t.Errorf("in-flight reads=%d want %d", st.reads.Load()-1, slots)
			}
			finish()
			for _, done := range results {
				r := verifierAnnReceive(t, done)
				if fail {
					verifierAnnIDs(t, r, 503, "", "")
				} else {
					verifierAnnIDs(t, r, 200, "", "critical,regular")
				}
			}
			if !fail && ninth != nil {
				verifierAnnIDs(t, verifierAnnReceive(t, ninth), 200, "", "critical,regular")
			}
			t.Logf("capped at %d simultaneous store reads", slots)
		})
	}
}

func TestVerifierAnnouncementDoesNotStarveOtherEndpoints(t *testing.T) {
	const slots = 8
	clock := &testClock{t: t0}
	started, release := make(chan struct{}, slots), make(chan struct{})
	var once sync.Once
	finish := func() { once.Do(func() { close(release) }) }
	defer finish()
	st := &verifierAnnStore{read: func(_ int32, _ context.Context, _ time.Time, _ store.AnnouncementQuery) ([]store.Announcement, error) {
		started <- struct{}{}
		<-release
		return nil, errors.New("down")
	}}
	radio, discover := &fakeRadio{}, &fakeDiscoverer{}
	h := newAnnHandler(st, clock, httpapi.WithRadio(radio), httpapi.WithDiscoverer(discover))
	var blocked []<-chan *httptest.ResponseRecorder
	for i := 0; i < slots; i++ {
		_, d := verifierAnnRequest(h, fmt.Sprintf("%s?build=%d", verifierAnnPath, 18+i))
		blocked = append(blocked, d)
	}
	for i := 0; i < slots; i++ {
		verifierAnnReceive(t, started)
	}
	for _, ep := range []struct {
		path, body string
		count      func() int
	}{
		{searchRadioURL, `{"stations":[]}`, func() int { return radio.count("search") }},
		{trendingURL, `{"podcasts":[]}`, func() int { return discover.count("trending") }},
	} {
		for i := 0; i < 2; i++ {
			_, d := verifierAnnRequest(h, ep.path)
			r := verifierAnnReceive(t, d)
			if r.Code != 200 || r.Header().Get("X-Cache") != "" || strings.TrimSpace(r.Body.String()) != ep.body {
				t.Errorf("%s got %d %q %s", ep.path, r.Code, r.Header().Get("X-Cache"), r.Body)
			}
		}
		if n := ep.count(); n != 1 {
			t.Errorf("%s fetches=%d want 1", ep.path, n)
		} else {
			t.Logf("%s fetches=%d for 2 requests with all announcement slots occupied", ep.path, n)
		}
	}
	finish()
	for _, d := range blocked {
		verifierAnnIDs(t, verifierAnnReceive(t, d), 503, "", "")
	}
}

func TestVerifierAnnouncementInvalidateWhileExpired(t *testing.T) {
	base, clock := verifierAnnPair(t), &testClock{t: t0}
	oldStarted, release := make(chan struct{}), make(chan struct{})
	var once sync.Once
	finish := func() { once.Do(func() { close(release) }) }
	defer finish()
	st := &verifierAnnStore{read: func(n int32, ctx context.Context, at time.Time, q store.AnnouncementQuery) ([]store.Announcement, error) {
		if n == 2 {
			close(oldStarted)
			<-release
			return nil, errors.New("old read failed")
		}
		return base.ListCurrentAnnouncements(ctx, at, q)
	}}
	inv := &httpapi.AnnouncementsInvalidator{}
	h := newAnnHandler(st, clock, httpapi.WithAnnouncementsInvalidator(inv))
	do(h, verifierAnnPath, "")
	clock.advance(2 * time.Minute)
	_, old := verifierAnnRequest(h, verifierAnnPath)
	verifierAnnReceive(t, oldStarted)
	if err := base.CreateAnnouncement(context.Background(), annOf("published"), clock.now()); err != nil {
		t.Fatal(err)
	}
	inv.Invalidate()
	_, post := verifierAnnRequest(h, verifierAnnPath)
	verifierAnnIDs(t, verifierAnnReceive(t, post), 200, "", "critical,published,regular")
	finish()
	verifierAnnIDs(t, verifierAnnReceive(t, old), 200, "stale", "regular")
	verifierAnnIDs(t, do(h, verifierAnnPath, ""), 200, "", "critical,published,regular")
	if st.reads.Load() != 3 {
		t.Errorf("reads=%d want 3", st.reads.Load())
	}
}
