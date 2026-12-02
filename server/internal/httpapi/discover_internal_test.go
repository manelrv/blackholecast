package httpapi

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"testing"
	"time"
)

// A shared fetch that never answers is cut at the guard's deadline, even when
// the caller that started it is gone, and its slot is freed.
func TestFlightFetchHasDeadline(t *testing.T) {
	now := func() time.Time { return time.Unix(1_000_000, 0) }
	g := &fetchGuard{
		slots: make(chan struct{}, 1), timeout: 30 * time.Millisecond, backoff: time.Minute,
		logger: slog.New(slog.NewTextHandler(io.Discard, nil)), logCap: &rejectLog{now: now}, busyLog: &busyLog{now: now},
	}
	c := newFlightCache[int]("test", 10, now, g)
	ctx, cancel := context.WithCancel(context.Background())
	ended := make(chan error, 1)
	fetch := func(ctx context.Context) (int, time.Duration, error) {
		<-ctx.Done() // upstream never answers
		ended <- ctx.Err()
		return 0, 0, ctx.Err()
	}
	waited := make(chan error, 1)
	go func() { _, _, err := c.do(ctx, "k", fetch); waited <- err }()
	cancel() // the caller leaves; the fetch must still end by itself
	if err := <-waited; !errors.Is(err, context.Canceled) {
		t.Fatalf("caller err = %v", err)
	}
	select {
	case err := <-ended:
		if !errors.Is(err, context.DeadlineExceeded) {
			t.Errorf("fetch ended with %v, want deadline exceeded", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("shared fetch has no deadline")
	}
	deadline := time.Now().Add(5 * time.Second)
	for len(g.slots) != 0 {
		if time.Now().After(deadline) {
			t.Fatal("slot not released after the deadline")
		}
		time.Sleep(time.Millisecond)
	}
}
