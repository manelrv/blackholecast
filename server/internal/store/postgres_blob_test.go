package store

import (
	"context"
	"fmt"
	"strings"
	"testing"
	"time"
)

const (
	pgBlobA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	pgBlobB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	pgBlobC = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
)

var pgLimits = BlobLimits{MaxBytes: 1 << 20, MaxCount: 100}

func pgSHA(n int) string { return fmt.Sprintf("%064x", n) }

// transcript_blobs and sync_generated_transcripts have the shape migrations 0018 and 0019 document.
func TestTranscriptTablesShape(t *testing.T) {
	p := openSchema(t)
	var pk, fk string
	if err := p.pool.QueryRow(context.Background(), `SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid = 'transcript_blobs'::regclass AND contype = 'p'`).Scan(&pk); err != nil || pk != "PRIMARY KEY (user_id, id, sha256)" {
		t.Errorf("transcript_blobs primary key = %q, %v", pk, err)
	}
	if err := p.pool.QueryRow(context.Background(), `SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid = 'transcript_blobs'::regclass AND contype = 'f'`).Scan(&fk); err != nil || !strings.Contains(fk, "REFERENCES users(id) ON DELETE CASCADE") {
		t.Errorf("transcript_blobs foreign key = %q, %v", fk, err)
	}
	want := "[user_id/uuid/NO/ id/text/NO/C body/bytea/NO/ size_raw/bigint/NO/ size_gz/bigint/NO/ sha256/text/NO/ created_at/timestamp with time zone/NO/]"
	if got := tableShape(t, p, "transcript_blobs"); got != want {
		t.Errorf("transcript_blobs columns = %s, want %s", got, want)
	}
	keysAndIndexes(t, p, "sync_generated_transcripts", "PRIMARY KEY (user_id, id)")
	want = "[user_id/uuid/NO/ id/text/NO/C feed_url/text/NO/ guid/text/NO/ language/text/NO/ model/text/NO/ size/bigint/NO/ sha256/text/NO/ created_at/bigint/NO/ removed/boolean/NO/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/ platform/text/YES/]"
	if got := tableShape(t, p, "sync_generated_transcripts"); got != want {
		t.Errorf("sync_generated_transcripts columns = %s, want %s", got, want)
	}
}

// The database refuses rows the API never lets through (defence in depth).
func TestTranscriptTablesConstraints(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	ctx := context.Background()
	const insMeta = `INSERT INTO sync_generated_transcripts (user_id, id, feed_url, guid, language, model, size, sha256, created_at, removed, updated_at, device_id, seq)
		VALUES ($1, $2, 'https://f.example/rss', 'g', $3, $4, $5, $6, 1, false, 1, 'd', 1)`
	if _, err := p.pool.Exec(ctx, insMeta, u, pgBlobA, "", "", int64(0), pgSHA(1)); err != nil {
		t.Fatalf("valid row (empty language and model, size 0): %v", err)
	}
	if _, err := p.pool.Exec(ctx, insMeta, u, pgBlobB, strings.Repeat("é", 16), strings.Repeat("é", 64), int64(5<<20), pgSHA(2)); err != nil {
		t.Fatalf("valid row (largest text, 5 MiB): %v", err)
	}
	for name, args := range map[string][]any{
		"id not hex":         {u, strings.Repeat("g", 64), "en", "m", int64(1), pgSHA(3)},
		"id upper case":      {u, strings.ToUpper(pgBlobC), "en", "m", int64(1), pgSHA(3)},
		"id too short":       {u, "abc", "en", "m", int64(1), pgSHA(3)},
		"language over 16":   {u, pgBlobC, strings.Repeat("é", 17), "m", int64(1), pgSHA(3)},
		"model over 64":      {u, pgBlobC, "en", strings.Repeat("é", 65), int64(1), pgSHA(3)},
		"negative size":      {u, pgBlobC, "en", "m", int64(-1), pgSHA(3)},
		"sha256 upper case":  {u, pgBlobC, "en", "m", int64(1), strings.ToUpper(strings.Repeat("ab", 32))},
		"sha256 not 64 long": {u, pgBlobC, "en", "m", int64(1), "abcd"},
		"duplicate id":       {u, pgBlobA, "en", "m", int64(1), pgSHA(3)},
	} {
		if _, err := p.pool.Exec(ctx, insMeta, args...); err == nil {
			t.Errorf("%s: row accepted", name)
		}
	}
	const insBlob = `INSERT INTO transcript_blobs (user_id, id, body, size_raw, size_gz, sha256, created_at) VALUES ($1, $2, '\x00', $3, $4, $5, now())`
	for name, args := range map[string][]any{
		"negative raw size": {u, pgBlobC, int64(-1), int64(1), pgSHA(3)},
		"negative gz size":  {u, pgBlobC, int64(1), int64(-1), pgSHA(3)},
		"id not hex":        {u, "xyz", int64(1), int64(1), pgSHA(3)},
		"sha256 not hex":    {u, pgBlobC, int64(1), int64(1), strings.Repeat("z", 64)},
	} {
		if _, err := p.pool.Exec(ctx, insBlob, args...); err == nil {
			t.Errorf("blob %s: row accepted", name)
		}
	}
}

func TestBlobsGoWithTheUser(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	a, b := syncUser(t, p, "a@example.com"), syncUser(t, p, "b@example.com")
	for _, id := range []string{a, b} {
		if _, err := p.Put(ctx, PutBlobParams{UserID: id, Blob: Blob{ID: pgBlobA, Body: []byte("x"), SizeRaw: 1, SHA256: pgSHA(1)}, Limits: pgLimits, Now: time.UnixMilli(1000)}); err != nil {
			t.Fatal(err)
		}
	}
	if err := p.DeleteUser(ctx, a); err != nil {
		t.Fatal(err)
	}
	if n := countRows(t, p, "transcript_blobs", a); n != 0 {
		t.Errorf("%d blobs of the deleted user remain", n)
	}
	if n := countRows(t, p, "transcript_blobs", b); n != 1 {
		t.Errorf("the other user has %d blobs, want 1", n)
	}
}

// PurgeOrphanBlobs deletes the blobs no live metadata with the same hash describes, once they are older than the grace.
func TestPurgeOrphanBlobs(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	u := syncUser(t, p, "a@example.com")
	old, fresh := time.UnixMilli(1_000_000), time.UnixMilli(5_000_000)
	cutoff := time.UnixMilli(2_000_000)
	put := func(id string, n int, at time.Time) {
		t.Helper()
		if _, err := p.Put(ctx, PutBlobParams{UserID: u, Blob: Blob{ID: id, Body: []byte("x"), SizeRaw: 1, SHA256: pgSHA(n)}, Limits: pgLimits, Now: at}); err != nil {
			t.Fatal(err)
		}
	}
	meta := func(id string, n int, removed bool) SyncGeneratedTranscript {
		return SyncGeneratedTranscript{ID: id, FeedURL: "https://f.example/rss", GUID: "g", SHA256: pgSHA(n), Removed: removed, SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}}
	}
	// A: live metadata with the same hash (kept). B: no metadata, old (purged). C: tombstone, old (purged).
	// D: live metadata with another hash, old (purged). E: no metadata but fresh (kept, an upload ahead of its metadata).
	const pgBlobD, pgBlobE = "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd", "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
	for i, id := range []string{pgBlobA, pgBlobB, pgBlobC, pgBlobD} {
		put(id, i+1, old)
	}
	put(pgBlobE, 5, fresh)
	_, err := p.Sync(ctx, SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: SyncPageSize, Changes: SyncChanges{GeneratedTranscript: []SyncGeneratedTranscript{
		meta(pgBlobA, 1, false), meta(pgBlobC, 3, true), meta(pgBlobD, 99, false)}}})
	if err != nil {
		t.Fatal(err)
	}
	n, err := p.PurgeOrphanBlobs(ctx, cutoff)
	if err != nil || n != 3 {
		t.Fatalf("PurgeOrphanBlobs = %d, %v; want 3", n, err)
	}
	for id, want := range map[string]bool{pgBlobA: true, pgBlobB: false, pgBlobC: false, pgBlobD: false, pgBlobE: true} {
		var n int
		if err := p.pool.QueryRow(ctx, "SELECT count(*) FROM transcript_blobs WHERE user_id = $1 AND id = $2", u, id).Scan(&n); err != nil {
			t.Fatal(err)
		}
		if (n == 1) != want {
			t.Errorf("blob %.1s: present = %v, want %v", id, n == 1, want)
		}
	}
}

// A sync that commits live metadata while the purge runs wins: the purge waits for the sync in flight (the user row lock) and then sees its metadata.
func TestPurgeOrphanBlobsKeepsTheVersionAConcurrentSyncMakesLive(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	u := syncUser(t, p, "a@example.com")
	if _, err := p.Put(ctx, PutBlobParams{UserID: u, Blob: Blob{ID: pgBlobA, Body: []byte("x"), SizeRaw: 1, SHA256: pgSHA(1)}, Limits: pgLimits, Now: time.UnixMilli(1000)}); err != nil {
		t.Fatal(err)
	}
	// The sync in flight: it holds the user row FOR KEY SHARE (as Sync does) and has written the metadata, uncommitted.
	tx, err := p.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var one int
	if err := tx.QueryRow(ctx, "SELECT 1 FROM users WHERE id = $1 FOR KEY SHARE", u).Scan(&one); err != nil {
		t.Fatal(err)
	}
	if _, err := tx.Exec(ctx, `INSERT INTO sync_generated_transcripts (user_id, id, feed_url, guid, language, model, size, sha256, created_at, removed, updated_at, device_id, seq)
		VALUES ($1, $2, 'https://f.example/rss', 'g', '', '', 1, $3, 1, false, 1, 'd', 1)`, u, pgBlobA, pgSHA(1)); err != nil {
		t.Fatal(err)
	}
	type result struct {
		n   int64
		err error
	}
	done := make(chan result, 1)
	go func() {
		n, err := p.PurgeOrphanBlobs(ctx, time.UnixMilli(2_000_000))
		done <- result{n, err}
	}()
	select {
	case r := <-done:
		t.Fatalf("the purge did not wait for the sync in flight: %+v", r)
	case <-time.After(300 * time.Millisecond):
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	r := <-done
	if r.err != nil || r.n != 0 {
		t.Fatalf("PurgeOrphanBlobs = %d, %v; want 0 (the concurrently committed metadata names the version)", r.n, r.err)
	}
	if got, err := p.Get(ctx, u, pgBlobA); err != nil || got.SHA256 != pgSHA(1) {
		t.Fatalf("the live version was purged: %v", err)
	}
}

// One row the database refuses to delete must not stop the cleanup of the other
// ids of the batch: the rest is deleted and the failure is reported.
func TestDeleteIfStaleMakesProgressPastAFailingRow(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	u := syncUser(t, p, "a@example.com")
	for i, id := range []string{pgBlobA, pgBlobB, pgBlobC} {
		if _, err := p.Put(ctx, PutBlobParams{UserID: u, Blob: Blob{ID: id, Body: []byte("x"), SizeRaw: 1, SHA256: pgSHA(i + 1)}, Limits: pgLimits, Now: time.UnixMilli(1000)}); err != nil {
			t.Fatal(err)
		}
	}
	// Every version is stale (no metadata, older than the cutoff); B cannot be deleted.
	if _, err := p.pool.Exec(ctx, `CREATE FUNCTION refuse_b() RETURNS trigger LANGUAGE plpgsql AS $$
		BEGIN IF OLD.id = '`+pgBlobB+`' THEN RAISE EXCEPTION 'refused'; END IF; RETURN OLD; END $$`); err != nil {
		t.Fatal(err)
	}
	if _, err := p.pool.Exec(ctx, "CREATE TRIGGER refuse_b BEFORE DELETE ON transcript_blobs FOR EACH ROW EXECUTE FUNCTION refuse_b()"); err != nil {
		t.Fatal(err)
	}
	err := p.DeleteIfStale(ctx, u, []string{pgBlobA, pgBlobB, pgBlobC}, time.UnixMilli(2_000_000))
	if err == nil {
		t.Error("DeleteIfStale = nil, want the failure of the row it could not delete")
	}
	for id, want := range map[string]int{pgBlobA: 0, pgBlobB: 1, pgBlobC: 0} {
		var n int
		if err := p.pool.QueryRow(ctx, "SELECT count(*) FROM transcript_blobs WHERE user_id = $1 AND id = $2", u, id).Scan(&n); err != nil {
			t.Fatal(err)
		}
		if n != want {
			t.Errorf("blob %.1s: %d versions left, want %d", id, n, want)
		}
	}
}

// waitFor polls until cond holds, failing the test after a few seconds.
func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s", what)
		}
		time.Sleep(20 * time.Millisecond)
	}
}

// A sync that writes generated transcripts in the order B, A and a cleanup that
// locks A, B used to deadlock: both take the metadata rows in id order now.
// The interleaving is forced: the sync is held (by an advisory lock taken in a
// trigger) right after it locked B, and the cleanup is started only once it
// holds A and waits.
func TestSyncAndCleanupLockTranscriptMetadataInTheSameOrder(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	u := syncUser(t, p, "a@example.com")
	meta := func(id string, n int, at int64) SyncGeneratedTranscript {
		return SyncGeneratedTranscript{ID: id, FeedURL: "https://f.example/rss", GUID: "g", SHA256: pgSHA(n), SyncStamp: SyncStamp{UpdatedAt: at, DeviceID: "d"}}
	}
	if _, err := p.Sync(ctx, SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: SyncPageSize, Changes: SyncChanges{GeneratedTranscript: []SyncGeneratedTranscript{
		meta(pgBlobA, 1, 1), meta(pgBlobB, 2, 1)}}}); err != nil {
		t.Fatal(err)
	}
	// Writing B's row takes advisory lock 4242 first, which the test holds.
	if _, err := p.pool.Exec(ctx, `CREATE FUNCTION hold_b() RETURNS trigger LANGUAGE plpgsql AS $$
		BEGIN IF NEW.id = '`+pgBlobB+`' THEN PERFORM pg_advisory_xact_lock(4242); END IF; RETURN NEW; END $$`); err != nil {
		t.Fatal(err)
	}
	if _, err := p.pool.Exec(ctx, "CREATE TRIGGER hold_b BEFORE UPDATE ON sync_generated_transcripts FOR EACH ROW EXECUTE FUNCTION hold_b()"); err != nil {
		t.Fatal(err)
	}
	gate, err := p.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer gate.Rollback(ctx) //nolint:errcheck
	if _, err := gate.Exec(ctx, "SELECT pg_advisory_xact_lock(4242)"); err != nil {
		t.Fatal(err)
	}
	waiting := func(advisory bool) bool {
		var n int
		if err := p.pool.QueryRow(ctx, `SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'
			AND (wait_event = 'advisory') = $1`, advisory).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n > 0
	}
	syncDone, cleanDone := make(chan error, 1), make(chan error, 1)
	go func() { // wins both rows; asks for B first
		_, err := p.Sync(ctx, SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: SyncPageSize, Changes: SyncChanges{GeneratedTranscript: []SyncGeneratedTranscript{
			meta(pgBlobB, 4, 2), meta(pgBlobA, 3, 2)}}})
		syncDone <- err
	}()
	waitFor(t, "the sync to be held after locking B", func() bool { return waiting(true) })
	go func() { cleanDone <- p.DeleteIfStale(ctx, u, []string{pgBlobA, pgBlobB}, time.UnixMilli(2_000_000)) }()
	waitFor(t, "the cleanup to wait for a row lock", func() bool { return waiting(false) })
	if err := gate.Rollback(ctx); err != nil { // let the sync go on
		t.Fatal(err)
	}
	for name, ch := range map[string]chan error{"sync": syncDone, "cleanup": cleanDone} {
		select {
		case err := <-ch:
			if err != nil {
				t.Errorf("%s: %v (deadlock?)", name, err)
			}
		case <-time.After(30 * time.Second):
			t.Fatalf("%s did not finish", name)
		}
	}
}
