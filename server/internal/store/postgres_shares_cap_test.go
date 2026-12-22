package store

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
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
		`SELECT count(*) FROM pg_indexes WHERE schemaname = current_schema() AND tablename = 'shares' AND indexdef LIKE '%(created_at)%'`).Scan(&n); err != nil || n != 1 {
		t.Errorf("created_at indexes = %d, %v; want 1", n, err)
	}
}

// A takedown that has deleted a record but not committed yet must not let a
// capped refresh of that same item slip past the cap: the refresh's snapshot
// still sees the old record, and once the delete commits the insert creates a
// new one (verifier's race, T11 risk item 4). The takedown runs as production
// runs it (takeDownShare on a transaction) and is held open; the refresh is
// started and observed blocked on it before the takedown commits.
func TestPostgresCappedRefreshRacingTakedownKeepsTheCap(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	today := time.Date(2026, 12, 22, 10, 0, 0, 0, time.UTC)
	yesterday := today.Add(-24 * time.Hour)
	if err := p.SetShareDailyCap(ctx, 1, today); err != nil {
		t.Fatal(err)
	}
	a := Share{Code: "raceaaaa", Kind: "radio", StationID: "curated:a", Title: "A"}
	b := Share{Code: "racebbbb", Kind: "radio", StationID: "curated:b", Title: "B"}
	if _, _, err := p.UpsertShare(ctx, a, yesterday); err != nil {
		t.Fatal(err)
	}
	if _, _, err := p.UpsertShare(ctx, b, today); err != nil {
		t.Fatal(err)
	}

	tx, err := p.pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.ReadCommitted})
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(context.Background()) //nolint:errcheck // no-op after Commit
	var holder int
	if err := tx.QueryRow(ctx, `SELECT pg_backend_pid()`).Scan(&holder); err != nil {
		t.Fatal(err)
	}
	if err := takeDownShare(ctx, tx, a.Code, today); err != nil {
		t.Fatal(err)
	}

	type result struct {
		created bool
		err     error
	}
	done := make(chan result, 1)
	refresh := a
	refresh.Code = "raceaaa2"
	go func() {
		_, created, err := p.UpsertShareCapped(ctx, refresh, today)
		done <- result{created, err}
	}()

	deadline := time.Now().Add(10 * time.Second)
	for {
		var blocked int
		if err := p.pool.QueryRow(ctx, `SELECT count(*) FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))`, holder).Scan(&blocked); err != nil {
			t.Fatal(err)
		}
		if blocked > 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the capped refresh never blocked on the takedown")
		}
		time.Sleep(20 * time.Millisecond)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	var got result
	select {
	case got = <-done:
	case <-time.After(10 * time.Second):
		t.Fatal("the capped refresh never finished")
	}
	n, cerr := p.CountSharesCreatedSince(ctx, time.Date(2026, 12, 22, 0, 0, 0, 0, time.UTC))
	if cerr != nil {
		t.Fatal(cerr)
	}
	if !errors.Is(got.err, ErrShareCapReached) || got.created || n != 1 {
		t.Errorf("after the takedown: created=%v err=%v, stored today=%d; want ErrShareCapReached, false, 1", got.created, got.err, n)
	}
}
