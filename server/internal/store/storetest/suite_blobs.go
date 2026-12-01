package storetest

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"testing"

	"blackholecast/server/internal/store"
)

// BlobFixture is a store that also keeps transcript blobs: the fake and
// Postgres both are one.
type BlobFixture interface {
	store.Store
	store.BlobStore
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
	usage := func(t *testing.T, s BlobFixture, u store.User) store.BlobUsage {
		t.Helper()
		g, err := s.Usage(ctx, u.ID)
		if err != nil {
			t.Fatal(err)
		}
		return g
	}

	sub("put then get returns the same blob, a second put replaces it", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		a := blobOf(blobIDA, 10, "one")
		if created, err := put(t, s, u, a, roomy); err != nil || !created {
			t.Fatalf("first put = %v, %v", created, err)
		}
		got, err := s.Get(ctx, u.ID, blobIDA)
		if err != nil || got.ID != a.ID || !bytes.Equal(got.Body, a.Body) || got.SizeRaw != a.SizeRaw || got.SHA256 != a.SHA256 {
			t.Fatalf("Get = %+v, %v; want %+v", got, err, a)
		}
		b := blobOf(blobIDA, 4, "two")
		if created, err := put(t, s, u, b, roomy); err != nil || created {
			t.Fatalf("replacing put = %v, %v", created, err)
		}
		got, _ = s.Get(ctx, u.ID, blobIDA)
		if !bytes.Equal(got.Body, b.Body) || got.SHA256 != b.SHA256 {
			t.Errorf("not replaced: %+v", got)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 1, Bytes: 4}) {
			t.Errorf("usage = %+v", g)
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
		put(t, s, a, blobOf(blobIDA, 3, "a"), roomy)
		if _, err := s.Get(ctx, b.ID, blobIDA); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("b.Get = %v", err)
		}
		if err := s.Delete(ctx, b.ID, blobIDA, ""); err != nil {
			t.Fatal(err)
		}
		if _, err := s.Get(ctx, a.ID, blobIDA); err != nil {
			t.Errorf("a lost its blob: %v", err)
		}
		if g := usage(t, s, b); g != (store.BlobUsage{}) {
			t.Errorf("b usage = %+v", g)
		}
	})

	sub("the count quota refuses a new blob over the limit and still allows a replacement", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		l := store.BlobLimits{MaxBytes: 1 << 20, MaxCount: 2}
		put(t, s, u, blobOf(blobIDA, 1, "a"), l)
		put(t, s, u, blobOf(blobIDB, 1, "b"), l)
		if _, err := put(t, s, u, blobOf(blobIDC, 1, "c"), l); !errors.Is(err, store.ErrQuotaExceeded) {
			t.Fatalf("third blob = %v, want ErrQuotaExceeded", err)
		}
		if _, err := s.Get(ctx, u.ID, blobIDC); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("refused blob was stored: %v", err)
		}
		if created, err := put(t, s, u, blobOf(blobIDA, 2, "a2"), l); err != nil || created {
			t.Errorf("replacement at the limit = %v, %v", created, err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 2, Bytes: 3}) {
			t.Errorf("usage = %+v", g)
		}
	})

	sub("the byte quota counts compressed bytes and a replacement only its net size", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		l := store.BlobLimits{MaxBytes: 10, MaxCount: 100}
		put(t, s, u, blobOf(blobIDA, 6, "a"), l)
		if _, err := put(t, s, u, blobOf(blobIDB, 5, "b"), l); !errors.Is(err, store.ErrQuotaExceeded) {
			t.Fatalf("6+5 > 10 = %v, want ErrQuotaExceeded", err)
		}
		if _, err := put(t, s, u, blobOf(blobIDB, 4, "b"), l); err != nil { // 6+4 = 10: exactly the limit
			t.Fatalf("6+4 = %v", err)
		}
		if created, err := put(t, s, u, blobOf(blobIDA, 6, "a2"), l); err != nil || created { // same size, net 0
			t.Fatalf("same-size replacement = %v, %v", created, err)
		}
		if _, err := put(t, s, u, blobOf(blobIDA, 7, "a3"), l); !errors.Is(err, store.ErrQuotaExceeded) {
			t.Fatalf("growing replacement over the limit = %v", err)
		}
		if g := usage(t, s, u); g != (store.BlobUsage{Count: 2, Bytes: 10}) {
			t.Errorf("usage = %+v (a refused put must change nothing)", g)
		}
		got, _ := s.Get(ctx, u.ID, blobIDA)
		if len(got.Body) != 6 {
			t.Errorf("refused replacement changed the stored blob: %d bytes", len(got.Body))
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

	sub("delete removes the blob, unless its hash is the one to keep", func(t *testing.T, s BlobFixture) {
		u := newUser(t, s, "a@example.com")
		a := blobOf(blobIDA, 2, "keep")
		put(t, s, u, a, roomy)
		if err := s.Delete(ctx, u.ID, blobIDA, a.SHA256); err != nil {
			t.Fatal(err)
		}
		if _, err := s.Get(ctx, u.ID, blobIDA); err != nil {
			t.Fatalf("a blob with the kept hash was deleted: %v", err)
		}
		if err := s.Delete(ctx, u.ID, blobIDA, blobOf(blobIDA, 2, "other").SHA256); err != nil {
			t.Fatal(err)
		}
		if _, err := s.Get(ctx, u.ID, blobIDA); !errors.Is(err, store.ErrNotFound) {
			t.Fatalf("a blob with another hash survived: %v", err)
		}
		put(t, s, u, a, roomy)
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
