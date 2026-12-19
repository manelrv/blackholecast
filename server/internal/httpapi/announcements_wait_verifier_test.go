package httpapi

import (
	"context"
	"errors"
	"log/slog"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

type verifierSlotCtx struct {
	context.Context
	once    sync.Once
	entered chan struct{}
}

func (c *verifierSlotCtx) Done() <-chan struct{} {
	c.once.Do(func() { close(c.entered) })
	return c.Context.Done()
}

type verifierSlotResult struct {
	v     int
	stale bool
	err   error
}

func verifierSlotCache() *flightCache[int] {
	now := time.Unix(12345, 0)
	clock := func() time.Time { return now }
	c := newFlightCache[int]("verifier", 8, clock, newFetchGuard(config{now: clock, logger: slog.Default()}))
	c.blockingStale = 3 * time.Minute
	c.entries["key"] = flightEntry[int]{v: 1, stored: now.Add(-2 * time.Minute), expires: now.Add(-time.Minute), retryAfter: now.Add(time.Minute)}
	return c
}

func verifierSlotReceive[T any](t *testing.T, ch <-chan T) T {
	t.Helper()
	select {
	case v := <-ch:
		return v
	case <-time.After(3 * time.Second):
		t.Fatal("cache operation did not exit")
		var zero T
		return zero
	}
}

func verifierSlotFill(t *testing.T, g *fetchGuard) func() {
	t.Helper()
	for i := 0; i < 8; i++ {
		if !g.acquire(false) {
			t.Fatal("could not fill guard")
		}
	}
	var once sync.Once
	return func() {
		once.Do(func() {
			for i := 0; i < 8; i++ {
				g.release(false)
			}
		})
	}
}

func verifierSlotStartWaiters(t *testing.T, c *flightCache[int], ctx context.Context, key string, fetch func(context.Context) (int, time.Duration, error), n int) <-chan verifierSlotResult {
	t.Helper()
	done := make(chan verifierSlotResult, n)
	var entered []<-chan struct{}
	for i := 0; i < n; i++ {
		watched := &verifierSlotCtx{Context: ctx, entered: make(chan struct{})}
		entered = append(entered, watched.entered)
		go func() { v, s, e := c.do(watched, key, fetch); done <- verifierSlotResult{v, s, e} }()
	}
	for _, ch := range entered {
		select {
		case <-ch:
		case r := <-done:
			t.Fatalf("returned without waiting: %+v", r)
		case <-time.After(2 * time.Second):
			t.Fatal("did not enter wait")
		}
	}
	return done
}

func TestVerifierSlotCancelWhileFull(t *testing.T) {
	c := verifierSlotCache()
	release := verifierSlotFill(t, c.guard)
	defer release()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	const n = 24
	var reads atomic.Int32
	fetch := func(context.Context) (int, time.Duration, error) { reads.Add(1); return 2, time.Minute, nil }
	done := verifierSlotStartWaiters(t, c, ctx, "missing", fetch, n)
	cancel()
	for i := 0; i < n; i++ {
		r := verifierSlotReceive(t, done)
		if !errors.Is(r.err, context.Canceled) || r.stale {
			t.Errorf("waiter %d: %+v", i, r)
		}
	}
	if len(c.guard.slots) != 8 || reads.Load() != 0 || len(c.calls) != 0 {
		t.Errorf("slots=%d reads=%d calls=%d", len(c.guard.slots), reads.Load(), len(c.calls))
	}
	release()
	v, s, e := c.do(context.Background(), "missing", fetch)
	if v != 2 || s || e != nil || reads.Load() != 1 || len(c.guard.slots) != 0 {
		t.Fatalf("fresh request after cancellation: %d %v %v, reads=%d slots=%d", v, s, e, reads.Load(), len(c.guard.slots))
	}
	t.Logf("%d canceled waiters returned; 0 reads before slot release; all 8 slots reusable", n)
}

func TestVerifierSlotDeadlineWhileFull(t *testing.T) {
	c := verifierSlotCache()
	release := verifierSlotFill(t, c.guard)
	defer release()
	fetch := func(context.Context) (int, time.Duration, error) { panic("read with full guard") }
	start := time.Now()
	v, stale, err := c.do(context.Background(), "key", fetch)
	elapsed := time.Since(start)
	if v != 1 || !stale || err != nil || elapsed < 900*time.Millisecond || elapsed > 2*time.Second || len(c.guard.slots) != 8 || len(c.calls) != 0 {
		t.Errorf("fallback: %d %v %v elapsed=%v slots=%d calls=%d", v, stale, err, elapsed, len(c.guard.slots), len(c.calls))
	}
	t.Logf("full guard fallback took %v; all 8 slots still accounted for", elapsed)
}

func TestVerifierSlotOutageSharingAndReadDeadline(t *testing.T) {
	c := verifierSlotCache()
	c.guard.timeout = time.Second
	var reads atomic.Int32
	fetch := func(ctx context.Context) (int, time.Duration, error) {
		reads.Add(1)
		<-ctx.Done()
		return 0, 0, ctx.Err()
	}
	const n = 32
	results := verifierSlotStartWaiters(t, c, context.Background(), "key", fetch, n)
	for i := 0; i < n; i++ {
		r := verifierSlotReceive(t, results)
		if r.v != 1 || !r.stale || r.err != nil {
			t.Errorf("caller %d: %+v", i, r)
		}
	}
	if reads.Load() != 1 || len(c.guard.slots) != 0 || len(c.calls) != 0 {
		t.Errorf("reads=%d slots=%d calls=%d", reads.Load(), len(c.guard.slots), len(c.calls))
	}
	t.Logf("%d overlapping callers shared %d timed-out read; zero remaining slots/calls", n, reads.Load())
}

func TestVerifierSlotFastFailureRateIsNotBackedOff(t *testing.T) {
	c := verifierSlotCache()
	var reads atomic.Int32
	fetch := func(context.Context) (int, time.Duration, error) {
		reads.Add(1)
		return 0, 0, errors.New("store offline")
	}
	const requests = 32
	for i := 0; i < requests; i++ {
		v, s, e := c.do(context.Background(), "key", fetch)
		if v != 1 || !s || e != nil {
			t.Fatalf("request %d: %d %v %v", i, v, s, e)
		}
	}
	if len(c.guard.slots) != 0 || len(c.calls) != 0 {
		t.Errorf("slots=%d calls=%d", len(c.guard.slots), len(c.calls))
	}
	t.Logf("%d non-overlapping requests inside previous backoff: %d failed store reads", requests, reads.Load())
}
