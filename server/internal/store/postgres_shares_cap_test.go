package store

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"
)

// Concurrent creations never go over the daily cap: the check and the insert
// run under one advisory lock, so every creation sees the ones that committed
// before it (S5 of odd/tasks/launch-fixes.md, risk item 4).
func TestPostgresDailyCapHoldsUnderConcurrentCreates(t *testing.T) {
	const cap, workers = 5, 60
	p := openSchema(t)
	ctx := context.Background()
	now := time.Date(2026, 12, 22, 10, 0, 0, 0, time.UTC)
	if err := p.SetShareDailyCap(ctx, cap, now); err != nil {
		t.Fatal(err)
	}
	var (
		wg               sync.WaitGroup
		mu               sync.Mutex
		created, refused int
	)
	start := make(chan struct{})
	for i := range workers {
		wg.Add(1)
		go func() {
			defer wg.Done()
			s := Share{Code: fmt.Sprintf("conc%05d", i), Kind: "radio", StationID: fmt.Sprintf("curated:s%d", i), Title: "Station"}
			<-start
			_, made, err := p.UpsertShareCapped(ctx, s, now)
			mu.Lock()
			defer mu.Unlock()
			switch {
			case err == nil && made:
				created++
			case errors.Is(err, ErrShareCapReached):
				refused++
			default:
				t.Errorf("worker %d: created=%v err=%v", i, made, err)
			}
		}()
	}
	close(start)
	wg.Wait()
	if created != cap || refused != workers-cap {
		t.Errorf("created %d, refused %d; want %d and %d", created, refused, cap, workers-cap)
	}
	if n, err := p.CountSharesCreatedSince(ctx, time.Date(2026, 12, 22, 0, 0, 0, 0, time.UTC)); err != nil || n != cap {
		t.Errorf("stored today = %d, %v; want %d", n, err, cap)
	}
}

// Two servers claiming the same day's alert: exactly one wins.
func TestPostgresCapAlertClaimIsAtomic(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	day := time.Date(2026, 12, 22, 0, 0, 0, 0, time.UTC)
	var (
		wg   sync.WaitGroup
		mu   sync.Mutex
		wins int
	)
	for range 20 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			ok, err := p.ClaimShareCapAlert(ctx, day)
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
		t.Errorf("%d claims won, want 1", wins)
	}
}

// Counting records since a day start must not scan the table.
func TestPostgresSharesHaveACreatedAtIndex(t *testing.T) {
	p := openSchema(t)
	var n int
	if err := p.pool.QueryRow(context.Background(),
		`SELECT count(*) FROM pg_indexes WHERE tablename = 'shares' AND indexdef LIKE '%(created_at)%'`).Scan(&n); err != nil || n != 1 {
		t.Errorf("created_at indexes = %d, %v; want 1", n, err)
	}
}
