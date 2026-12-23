package store

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"
)

// Concurrent code reservations never go over the global login email budget:
// the count and the insert run under one advisory lock, so every reservation
// sees the ones that committed before it (S9 of odd/tasks/launch-fixes.md).
func TestPostgresLoginMailCapHoldsUnderConcurrentReservations(t *testing.T) {
	const cap, workers = 5, 60
	p := openSchema(t)
	ctx := context.Background()
	now := time.Date(2026, 12, 23, 10, 0, 0, 0, time.UTC)
	if err := p.SetLoginMailDailyCap(ctx, cap, now); err != nil {
		t.Fatal(err)
	}
	var (
		wg                sync.WaitGroup
		mu                sync.Mutex
		reserved, refused int
	)
	start := make(chan struct{})
	for i := range workers {
		wg.Add(1)
		go func() {
			defer wg.Done()
			// Half the workers share three addresses, so the per-address lock
			// and the global lock are both contended.
			email := fmt.Sprintf("w%d@example.com", i)
			if i%2 == 0 {
				email = fmt.Sprintf("shared%d@example.com", i%3)
			}
			<-start
			_, err := p.ReserveLoginCode(ctx, NewLoginCode{Email: email, Salt: make([]byte, 16), Hash: make([]byte, 32), Now: now, Expires: now.Add(time.Minute)},
				RateLimit{Max: 1000, Window: time.Hour})
			mu.Lock()
			defer mu.Unlock()
			switch {
			case err == nil:
				reserved++
			case errors.Is(err, ErrLoginMailLimit):
				refused++
			default:
				t.Errorf("worker %d: %v", i, err)
			}
		}()
	}
	close(start)
	wg.Wait()
	if reserved != cap || refused != workers-cap {
		t.Errorf("reserved %d, refused %d; want %d and %d", reserved, refused, cap, workers-cap)
	}
	if n, err := p.CountLoginMailSince(ctx, time.Date(2026, 12, 23, 0, 0, 0, 0, time.UTC)); err != nil || n != cap {
		t.Errorf("counted today = %d, %v; want %d", n, err, cap)
	}
}

// Two servers claiming the same day's alert: exactly one wins, per kind.
func TestPostgresLoginMailAlertClaimIsAtomic(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	day := time.Date(2026, 12, 23, 0, 0, 0, 0, time.UTC)
	for _, kind := range []string{LoginMailAlertWarn, LoginMailAlertCap} {
		var (
			wg   sync.WaitGroup
			mu   sync.Mutex
			wins int
		)
		for range 20 {
			wg.Add(1)
			go func() {
				defer wg.Done()
				ok, err := p.ClaimLoginMailAlert(ctx, kind, day)
				if err != nil {
					t.Error(err)
				}
				if ok {
					mu.Lock()
					wins++
					mu.Unlock()
				}
			}()
		}
		wg.Wait()
		if wins != 1 {
			t.Errorf("%s: %d callers won the claim, want 1", kind, wins)
		}
	}
}
