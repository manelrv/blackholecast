package storetest

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"testing"
	"time"

	"blackholecast/server/internal/store"
)

// BlobFixture is a store that also keeps transcript blobs: the fake and
// Postgres both are one.
type BlobFixture interface {
	store.Store
	store.BlobStore
	PurgeOrphanBlobs(ctx context.Context, olderThan time.Time) (int64, error)
}

const (
	blobIDA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	blobIDB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	blobIDC = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
)

var roomy = store.BlobLimits{MaxBytes: 1 << 20, MaxCount: 100}

func newUser(t *testing.T, s store.Store, email string) store.User {
	t.Helper()
	ctx := context.Background()
	if _, err := reserveActive(ctx, s, newCode(email, "111111", t0), lim); err != nil {
		t.Fatal(err)
	}
	u, err := s.SignIn(ctx, store.SignInParams{Email: email, Check: matches("111111"), MaxAttempts: 5, DeviceName: "d", Tokens: tokens(email, t0), Now: t0})
	if err != nil {
		t.Fatal(err)
	}
	return u
}

// blobOf is a blob of n body bytes (the content stands for gzip data, which the
// store never reads) with a SHA-256 made from tag.
func blobOf(id string, n int, tag string) store.Blob {
	return store.Blob{ID: id, Body: bytes.Repeat([]byte{'x'}, n), SizeRaw: int64(n) * 3, SHA256: fmt.Sprintf("%064x", len(tag)*7919+int(tag[0]))}
}

// RunBlobs executes the BlobStore contract against fixtures built by newStore
// (each subtest gets an empty one). Both the fake and Postgres must pass it.
func RunBlobs(t *testing.T, newStore func(t *testing.T) BlobFixture) {
	ctx := context.Background()
	sub := func(name string, fn func(t *testing.T, s BlobFixture)) {
		t.Run("blobs/"+name, func(t *testing.T) { fn(t, newStore(t)) })
	}
	put := func(t *testing.T, s BlobFixture, u store.User, b store.Blob, l store.BlobLimits) (bool, error) {
		t.Helper()
		return s.Put(ctx, store.PutBlobParams{UserID: u.ID, Blob: b, Limits: l, Now: t0})
	}
	syncGT := func(t *testing.T, s BlobFixture, u store.User, items ...store.SyncGeneratedTranscript) []string {
		r, err := s.Sync(ctx, store.SyncParams{UserID: u.ID, Changes: store.SyncChanges{GeneratedTranscript: items}, Now: t0, Limit: 500})
		if err != nil {
			t.Fatal(err)
		}
		return r.StaleBlobs
	}
	gt := func(id string, n, ms int64, removed bool) store.SyncGeneratedTranscript {
		g := transcriptEntry(id, n, stamp(t0.UnixMilli()+ms, "d"))
		g.Removed = removed
		return g
	}
	blobFor := func(g store.SyncGeneratedTranscript) store.Blob {
		return store.Blob{ID: g.ID, Body: []byte("x"), SHA256: g.SHA256}
	}
	cleanup := func(t *testing.T, s BlobFixture, u store.User, ids ...string) {
		t.Helper()
		if err := s.DeleteIfStale(ctx, u.ID, ids, t0.Add(time.Hour)); err != nil { // everything put at t0 is old enough
			t.Fatal(err)
		}
	}
	cleanupAt := func(t *testing.T, s BlobFixture, u store.User, olderThan time.Time, ids ...string) {
		t.Helper()
		if err := s.DeleteIfStale(ctx, u.ID, ids, olderThan); err != nil {
			t.Fatal(err)
		}
	}
	// has reports whether Get serves the live version with that hash.
	has := func(s BlobFixture, u store.User, id, sha string) bool {
		b, err := s.Get(ctx, u.ID, id)
		return err == nil && b.SHA256 == sha
	}
	usage := func(t *testing.T, s BlobFixture, u store.User) store.BlobUsage {
		t.Helper()
		g, err := s.Usage(ctx, u.ID)
		if err != nil {
			t.Fatal(err)
		}
		return g
	}

	sub("put then get returns the live version; another version is stored beside it and a repeated put is idempotent", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		cur := gt(blobIDA, 7, 0, false)
		a := blobFor(cur)
		a.Body, a.SizeRaw = bytes.Repeat([]byte{'x'}, 10), 30
		if created, err := put(t, s, u, a, roomy); err != nil || !created {
			t.Fatalf("first put = %v, %v", created, err)
		}
		if _, err := s.Get(ctx, u.ID, blobIDA); !errors.Is(err, store.ErrNotFound) {
			t.Fatalf("Get without live metadata = %v, want ErrNotFound", err)
		}
		syncGT(t, s, u, cur)
		got, err := s.Get(ctx, u.ID, blobIDA)
		if err != nil || got.ID != a.ID || !bytes.Equal(got.Body, a.Body) || got.SizeRaw != a.SizeRaw || got.SHA256 != a.SHA256 {
			t.Fatalf("Get = %+v, %v; want %+v", got, err, a)
		}
		other := blobFor(gt(blobIDA, 8, 0, false))
		other.Body = []byte("four")
		if created, err := put(t, s, u, other, roomy); err != nil || !created {
			t.Fatalf("another version = %v, %v (must not replace the first)", created, err)
		}
		if got, _ := s.Get(ctx, u.ID, blobIDA); got.SHA256 != a.SHA256 || !bytes.Equal(got.Body, a.Body) {
			t.Errorf("a late upload of another version changed what Get serves: %+v", got)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 2, Bytes: 14}) {
			t.Errorf("usage = %+v", g)
		}
		if created, err := put(t, s, u, a, roomy); err != nil || created {
			t.Errorf("repeated put = %v, %v; want idempotent", created, err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 2, Bytes: 14}) {
			t.Errorf("usage after a repeated put = %+v", g)
		}
	})

	sub("Get serves nothing for a tombstone or a version that is not stored", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		put(t, s, u, blobFor(gt(blobIDA, 7, 0, false)), roomy)
		syncGT(t, s, u, gt(blobIDA, 8, 1, false)) // names a version that is not stored
		if has(s, u, blobIDA, blobFor(gt(blobIDA, 7, 0, false)).SHA256) {
			t.Fatal("Get served a version the metadata does not name")
		}
		put(t, s, u, blobFor(gt(blobIDA, 8, 1, false)), roomy)
		syncGT(t, s, u, gt(blobIDA, 8, 2, true))
		if _, err := s.Get(ctx, u.ID, blobIDA); !errors.Is(err, store.ErrNotFound) {
			t.Fatalf("Get of a tombstone = %v", err)
		}
	})

	sub("a missing blob is not found", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		if _, err := s.Get(ctx, u.ID, blobIDA); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("Get = %v, want ErrNotFound", err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{}) {
			t.Errorf("usage = %+v", g)
		}
	})

	sub("a put for an unknown user is not found and stores nothing", func(t *testing.T, s BlobFixture) {
		if _, err := s.Put(ctx, store.PutBlobParams{UserID: noUser, Blob: blobOf(blobIDA, 1, "x"), Limits: roomy, Now: t0}); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("Put = %v, want ErrNotFound", err)
		}
	})

	sub("blobs of one account are invisible to another", func(t *testing.T, s BlobFixture) {
		a, b := newUser(t, s, "a@example.com"), newUser(t, s, "b@example.com")
		cur := gt(blobIDA, 7, 0, false)
		put(t, s, a, blobFor(cur), roomy)
		syncGT(t, s, a, cur)
		syncGT(t, s, b, cur) // the same metadata for b, but b has no bytes
		if _, err := s.Get(ctx, b.ID, blobIDA); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("b.Get = %v", err)
		}
		if err := s.Delete(ctx, b.ID, blobIDA, ""); err != nil {
			t.Fatal(err)
		}
		cleanup(t, s, b, blobIDA)
		if !has(s, a, blobIDA, cur.SHA256) {
			t.Error("a lost its blob")
		}
		if g := usage(t, s, b); g != (store.BlobUsage{}) {
			t.Errorf("b usage = %+v", g)
		}
	})

	sub("the count quota counts transcripts, refuses a new one over the limit and still allows another version of a stored one", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		l := store.BlobLimits{MaxBytes: 1 << 20, MaxCount: 2}
		put(t, s, u, blobOf(blobIDA, 1, "a"), l)
		put(t, s, u, blobOf(blobIDA, 1, "b"), l) // a second version of the same id is not a new transcript
		put(t, s, u, blobOf(blobIDB, 1, "b"), l)
		if _, err := put(t, s, u, blobOf(blobIDC, 1, "c"), l); !errors.Is(err, store.ErrQuotaExceeded) {
			t.Fatalf("third transcript = %v, want ErrQuotaExceeded", err)
		}
		if created, err := put(t, s, u, blobOf(blobIDA, 2, "a"), l); err != nil || created {
			t.Errorf("repeated put at the limit = %v, %v", created, err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 3, Bytes: 3}) { // the stored version is not rewritten
			t.Errorf("usage = %+v", g)
		}
	})

	sub("a regeneration at the count limit succeeds and a new transcript at the limit is still refused", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		l := store.BlobLimits{MaxBytes: 1 << 20, MaxCount: 2}
		ga, gb := gt(blobIDA, 1, 0, false), gt(blobIDB, 2, 0, false)
		syncGT(t, s, u, ga, gb)
		put(t, s, u, blobFor(ga), l)
		put(t, s, u, blobFor(gb), l)
		regen := gt(blobIDA, 3, 10, false) // another hash for A: a regeneration
		if created, err := put(t, s, u, blobFor(regen), l); err != nil || !created {
			t.Fatalf("regeneration at the limit = %v, %v", created, err)
		}
		if _, err := put(t, s, u, blobOf(blobIDC, 1, "c"), l); !errors.Is(err, store.ErrQuotaExceeded) {
			t.Fatalf("new transcript at the limit = %v, want ErrQuotaExceeded", err)
		}
		syncGT(t, s, u, regen)
		cleanupAt(t, s, u, t0.Add(time.Hour), blobIDA)
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 2, Bytes: 2}) {
			t.Errorf("usage after the regeneration = %+v", g)
		}
	})

	sub("a regeneration is judged by its size change against the byte quota", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		l := store.BlobLimits{MaxBytes: 10, MaxCount: 100}
		ga, gb := gt(blobIDA, 1, 0, false), gt(blobIDB, 2, 0, false)
		syncGT(t, s, u, ga, gb)
		sized := func(g store.SyncGeneratedTranscript, n int) store.Blob {
			return store.Blob{ID: g.ID, Body: bytes.Repeat([]byte{'x'}, n), SHA256: g.SHA256}
		}
		put(t, s, u, sized(ga, 6), l)
		put(t, s, u, sized(gb, 4), l) // exactly at the limit
		if _, err := put(t, s, u, sized(gt(blobIDA, 3, 10, false), 7), l); !errors.Is(err, store.ErrQuotaExceeded) {
			t.Fatalf("regeneration growing 6 to 7 (4+7 > 10) = %v, want ErrQuotaExceeded", err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 2, Bytes: 10}) {
			t.Fatalf("usage after the refusal = %+v", g)
		}
		if _, err := put(t, s, u, sized(gt(blobIDA, 4, 10, false), 5), l); err != nil { // 4+5 = 9
			t.Fatalf("regeneration shrinking 6 to 5 at the limit = %v", err)
		}
	})

	sub("the byte quota counts compressed bytes of every version and a repeated put only its net size", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		l := store.BlobLimits{MaxBytes: 10, MaxCount: 100}
		put(t, s, u, blobOf(blobIDA, 6, "a"), l)
		if _, err := put(t, s, u, blobOf(blobIDB, 5, "b"), l); !errors.Is(err, store.ErrQuotaExceeded) {
			t.Fatalf("6+5 > 10 = %v, want ErrQuotaExceeded", err)
		}
		if _, err := put(t, s, u, blobOf(blobIDB, 4, "b"), l); err != nil { // 6+4 = 10: exactly the limit
			t.Fatalf("6+4 = %v", err)
		}
		if created, err := put(t, s, u, blobOf(blobIDA, 6, "a"), l); err != nil || created { // same version, net 0
			t.Fatalf("same-size repeat = %v, %v", created, err)
		}
		if _, err := put(t, s, u, blobOf(blobIDA, 1, "a2"), l); !errors.Is(err, store.ErrQuotaExceeded) { // another version adds 1
			t.Fatalf("another version over the limit = %v", err)
		}
		if created, err := put(t, s, u, blobOf(blobIDA, 7, "a"), l); err != nil || created { // a stored version is never checked or rewritten
			t.Fatalf("repeat of a stored version over the limit = %v, %v", created, err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 2, Bytes: 10}) {
			t.Errorf("usage = %+v (a refused put must change nothing)", g)
		}
	})

	sub("a repeated put of a stored version is idempotent whatever the quota says", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		l := store.BlobLimits{MaxBytes: 10, MaxCount: 100}
		sized := func(g store.SyncGeneratedTranscript, n int) store.Blob {
			return store.Blob{ID: g.ID, Body: bytes.Repeat([]byte{'x'}, n), SHA256: g.SHA256}
		}
		ga, gb := gt(blobIDA, 1, 0, false), gt(blobIDB, 2, 0, false)
		syncGT(t, s, u, ga, gb)
		put(t, s, u, sized(ga, 6), l)
		put(t, s, u, sized(gb, 4), l)
		regen := gt(blobIDA, 3, 10, false)
		if _, err := put(t, s, u, sized(regen, 5), l); err != nil { // 4+5: the live 6 is being replaced
			t.Fatal(err)
		}
		// The pending 5 and the live 6 are both stored: re-uploading the live one adds nothing.
		if created, err := put(t, s, u, sized(ga, 6), l); err != nil || created {
			t.Fatalf("retry of the live version while a regeneration is pending = %v, %v", created, err)
		}
		// The regeneration became live; the cleanup keeps the old version inside its grace.
		syncGT(t, s, u, regen)
		cleanupAt(t, s, u, t0.Add(-time.Minute), blobIDA)
		if created, err := put(t, s, u, sized(regen, 5), l); err != nil || created {
			t.Fatalf("retry of the regeneration with the old version retained = %v, %v", created, err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 3, Bytes: 15}) {
			t.Errorf("usage = %+v (retries must change nothing)", g)
		}
	})

	sub("the quota is per user", func(t *testing.T, s BlobFixture) {
		a, b := newUser(t, s, "a@example.com"), newUser(t, s, "b@example.com")
		l := store.BlobLimits{MaxBytes: 5, MaxCount: 1}
		put(t, s, a, blobOf(blobIDA, 5, "a"), l)
		if _, err := put(t, s, b, blobOf(blobIDA, 5, "b"), l); err != nil {
			t.Errorf("b over a's usage: %v", err)
		}
	})

	sub("delete removes every version, except the one whose hash is to keep", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		a, b := blobOf(blobIDA, 2, "keep"), blobOf(blobIDA, 3, "other")
		put(t, s, u, a, roomy)
		put(t, s, u, b, roomy)
		if err := s.Delete(ctx, u.ID, blobIDA, a.SHA256); err != nil {
			t.Fatal(err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 1, Bytes: 2}) {
			t.Fatalf("usage after delete except = %+v", g)
		}
		if err := s.Delete(ctx, u.ID, blobIDA, ""); err != nil {
			t.Fatal(err)
		}
		if err := s.Delete(ctx, u.ID, blobIDA, ""); err != nil { // already gone
			t.Fatalf("deleting a missing blob = %v", err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{}) {
			t.Errorf("usage = %+v", g)
		}
	})

	sub("cleanup deletes the versions the current metadata does not name, and all of them for a tombstone", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		cur, next := gt(blobIDA, 7, 0, false), gt(blobIDA, 8, 1, false)
		put(t, s, u, blobFor(cur), roomy)
		put(t, s, u, blobFor(next), roomy)
		syncGT(t, s, u, cur)
		cleanup(t, s, u, blobIDA) // the winner stays, the unnamed version goes
		if !has(s, u, blobIDA, cur.SHA256) || usage(t, s, u).Count != 1 {
			t.Fatalf("cleanup with a live version: usage = %+v", usage(t, s, u))
		}
		put(t, s, u, blobFor(next), roomy)
		syncGT(t, s, u, gt(blobIDA, 8, 2, true))
		cleanup(t, s, u, blobIDA, blobIDA) // the second finds nothing
		if g := usage(t, s, u); g != (store.BlobUsage{}) {
			t.Fatalf("versions of a tombstone survived: %+v", g)
		}
		cleanup(t, s, u, blobIDC) // an id with no metadata and no blob
		cleanup(t, s, u)
	})

	sub("cleanup spares non-live versions younger than the cutoff, deletes older ones, and a tombstone loses every version at once", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		x, y := gt(blobIDA, 7, 0, false), gt(blobIDA, 8, 1, false)
		put(t, s, u, blobFor(x), roomy)
		put(t, s, u, blobFor(y), roomy) // created at t0
		syncGT(t, s, u, x)
		cleanupAt(t, s, u, t0.Add(-time.Minute), blobIDA) // y is younger than the cutoff
		if !has(s, u, blobIDA, x.SHA256) || usage(t, s, u).Count != 2 {
			t.Fatalf("a young non-live version was cleaned: usage = %+v", usage(t, s, u))
		}
		syncGT(t, s, u, y) // y wins later: it must still have its bytes
		if !has(s, u, blobIDA, y.SHA256) {
			t.Fatal("the version whose metadata won later has no bytes")
		}
		put(t, s, u, blobFor(x), roomy)
		cleanupAt(t, s, u, t0.Add(time.Minute), blobIDA) // x is now non-live and older than the cutoff
		if !has(s, u, blobIDA, y.SHA256) || usage(t, s, u).Count != 1 {
			t.Fatalf("an old non-live version survived: usage = %+v", usage(t, s, u))
		}
		put(t, s, u, blobFor(x), roomy)
		syncGT(t, s, u, gt(blobIDA, 8, 2, true))
		cleanupAt(t, s, u, t0.Add(-time.Hour), blobIDA) // a cutoff before every version: the tombstone still deletes all
		if g := usage(t, s, u); g != (store.BlobUsage{}) {
			t.Fatalf("versions of a tombstone survived: %+v", g)
		}
	})

	sub("the regenerate flow serves the old version until the new one's metadata wins, then cleans the old", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		x, y := gt(blobIDA, 7, 0, false), gt(blobIDA, 8, 1, false)
		put(t, s, u, blobFor(x), roomy)
		syncGT(t, s, u, x)
		put(t, s, u, blobFor(y), roomy)
		if !has(s, u, blobIDA, x.SHA256) || usage(t, s, u).Count != 2 {
			t.Fatal("both versions must coexist and X be served until Y's metadata arrives")
		}
		cleanup(t, s, u, syncGT(t, s, u, y)...)
		if !has(s, u, blobIDA, y.SHA256) || usage(t, s, u).Count != 1 {
			t.Fatalf("after Y won: usage = %+v", usage(t, s, u))
		}
	})

	sub("a late losing upload cannot change what is served, and is cleaned once its metadata loses", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		winner, loser := gt(blobIDA, 8, 5, false), gt(blobIDA, 7, 1, false)
		put(t, s, u, blobFor(winner), roomy)
		syncGT(t, s, u, winner)
		put(t, s, u, blobFor(loser), roomy) // arrives late
		if !has(s, u, blobIDA, winner.SHA256) {
			t.Fatal("the late upload changed what is served")
		}
		if ids := syncGT(t, s, u, loser); len(ids) != 0 {
			t.Fatalf("a losing item reported stale ids %v", ids)
		}
		cleanup(t, s, u, blobIDA)
		if !has(s, u, blobIDA, winner.SHA256) || usage(t, s, u).Count != 1 {
			t.Fatalf("after the loser's cleanup: usage = %+v", usage(t, s, u))
		}
	})

	sub("a batch with a tombstone then a live version, or two live versions, cleans each id once and keeps the final version", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		live, final := gt(blobIDA, 8, 1, false), gt(blobIDB, 9, 1, false)
		ids := syncGT(t, s, u, gt(blobIDA, 7, 0, true), live, gt(blobIDB, 7, 0, false), final)
		if len(ids) != 2 || ids[0] != blobIDA || ids[1] != blobIDB {
			t.Fatalf("ids = %v", ids)
		}
		put(t, s, u, blobFor(live), roomy)
		put(t, s, u, blobFor(final), roomy)
		put(t, s, u, blobFor(gt(blobIDB, 7, 0, false)), roomy)
		cleanup(t, s, u, ids...)
		if !has(s, u, blobIDA, live.SHA256) || !has(s, u, blobIDB, final.SHA256) || usage(t, s, u).Count != 2 {
			t.Fatalf("after the batch cleanup: usage = %+v", usage(t, s, u))
		}
	})

	sub("a delayed cleanup from an older sync keeps a version a newer sync made live", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		older := syncGT(t, s, u, gt(blobIDA, 7, 0, true))
		live := gt(blobIDA, 8, 1, false)
		syncGT(t, s, u, live)
		put(t, s, u, blobFor(live), roomy)
		cleanup(t, s, u, older...)
		if !has(s, u, blobIDA, live.SHA256) {
			t.Fatal("delayed cleanup deleted the live version")
		}
	})

	sub("the purge deletes old versions no live metadata names and keeps the live and the fresh ones", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		old, fresh := t0.Add(-48*time.Hour), t0
		cutoff := t0.Add(-24 * time.Hour)
		live, loser := gt(blobIDA, 7, 0, false), gt(blobIDA, 8, 0, false)
		putAt := func(g store.SyncGeneratedTranscript, at time.Time) {
			if _, err := s.Put(ctx, store.PutBlobParams{UserID: u.ID, Blob: blobFor(g), Limits: roomy, Now: at}); err != nil {
				t.Fatal(err)
			}
		}
		putAt(live, old)                       // live, old: kept
		putAt(loser, old)                      // another version of the same id, old: purged
		putAt(gt(blobIDB, 7, 0, false), old)   // no metadata, old: purged
		putAt(gt(blobIDC, 7, 0, false), fresh) // no metadata, fresh: kept (an upload ahead of its metadata)
		syncGT(t, s, u, live)
		n, err := s.PurgeOrphanBlobs(ctx, cutoff)
		if err != nil || n != 2 {
			t.Fatalf("PurgeOrphanBlobs = %d, %v; want 2", n, err)
		}
		if !has(s, u, blobIDA, live.SHA256) || usage(t, s, u).Count != 2 {
			t.Errorf("after the purge: usage = %+v", usage(t, s, u))
		}
	})

	sub("deleting the account deletes its blobs", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		put(t, s, u, blobOf(blobIDA, 2, "a"), roomy)
		if err := s.DeleteUser(ctx, u.ID); err != nil {
			t.Fatal(err)
		}
		if _, err := s.Get(ctx, u.ID, blobIDA); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("Get after DeleteUser = %v", err)
		}
	})
}
