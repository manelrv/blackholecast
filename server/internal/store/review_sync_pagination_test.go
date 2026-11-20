package store

import (
	"context"
	"testing"
	"time"
)

func TestReviewSyncReaderCannotPassUncommittedSequence(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "review@example.com")
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	put := func(cursor int64, ch SyncChanges) (SyncResult, error) {
		return p.Sync(ctx, SyncParams{UserID: u, Cursor: cursor, Changes: ch, Limit: 1, Now: time.UnixMilli(1)})
	}
	if _, err := put(0, SyncChanges{}); err != nil {
		t.Fatal(err)
	}
	tx, err := p.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(context.Background())
	if _, err := tx.Exec(ctx, `UPDATE sync_cursors SET last_seq = 1 WHERE user_id = $1`, u); err != nil {
		t.Fatal(err)
	}
	if _, err := tx.Exec(ctx, upsertSubscription, u, "https://example.test/a", "a", 0, false, 1, "a", 1); err != nil {
		t.Fatal(err)
	}
	type result struct {
		page SyncResult
		err  error
	}
	reader, writer := make(chan result, 1), make(chan result, 1)
	go func() { r, err := put(0, SyncChanges{}); reader <- result{r, err} }()
	go func() {
		r, err := put(0, SyncChanges{EpisodeStates: []SyncEpisodeState{{
			FeedURL: "https://example.test/b", GUID: "episode", SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "b"},
		}}})
		writer <- result{r, err}
	}()
	for {
		var waiting int
		if err := p.pool.QueryRow(ctx, `SELECT count(*) FROM pg_stat_activity
			WHERE datname = current_database() AND wait_event_type = 'Lock'
			AND (query LIKE 'SELECT last_seq FROM sync_cursors%' OR query LIKE 'INSERT INTO sync_cursors%')`).Scan(&waiting); err != nil {
			t.Fatal(err)
		}
		if waiting == 2 {
			break
		}
		select {
		case r := <-reader:
			t.Fatalf("reader returned before first writer committed: %+v, err = %v", r.page, r.err)
		case r := <-writer:
			t.Fatalf("second writer returned before first writer committed: %+v, err = %v", r.page, r.err)
		case <-time.After(10 * time.Millisecond):
		}
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	for _, out := range []chan result{reader, writer} {
		r := <-out
		if r.err != nil || r.page.Cursor != 1 || len(r.page.Changes) != 1 || r.page.Changes[0].Subscription == nil {
			t.Fatalf("first page = %+v, err = %v", r.page, r.err)
		}
		if out == writer && !r.page.More {
			t.Fatal("writer must see its own committed-to-be item on the next page")
		}
	}
	r, err := put(1, SyncChanges{})
	if err != nil || r.Cursor != 2 || r.More || len(r.Changes) != 1 || r.Changes[0].EpisodeState == nil {
		t.Fatalf("second page = %+v, err = %v", r, err)
	}
}
