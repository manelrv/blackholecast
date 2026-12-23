package store_test

import (
	"context"
	"testing"

	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
	"blackholecast/server/internal/store/storetest"
)

func TestPostgresSatisfiesStoreContract(t *testing.T) {
	pgtest.SchemaURL(t) // skips without TEST_DATABASE_URL, before any subtest
	storetest.Run(t, func(t *testing.T) store.Store {
		p, err := store.Open(context.Background(), pgtest.SchemaURL(t))
		if err != nil {
			t.Fatalf("Open: %v", err)
		}
		t.Cleanup(p.Close)
		return p
	})
}

func TestPostgresSatisfiesBlobContract(t *testing.T) {
	pgtest.SchemaURL(t) // skips without TEST_DATABASE_URL, before any subtest
	storetest.RunBlobs(t, func(t *testing.T) storetest.BlobFixture {
		p, err := store.Open(context.Background(), pgtest.SchemaURL(t))
		if err != nil {
			t.Fatalf("Open: %v", err)
		}
		t.Cleanup(p.Close)
		return p
	})
}

// The announcements live in the shared admin schema, not in the per-test
// schema, so each store starts by emptying that table.
func TestPostgresSatisfiesAnnouncementContract(t *testing.T) {
	pgtest.SchemaURL(t) // skips without TEST_DATABASE_URL, before any subtest
	storetest.RunAnnouncements(t, func(t *testing.T) store.AnnouncementStore {
		u := pgtest.SchemaURL(t)
		p, err := store.Open(context.Background(), u)
		if err != nil {
			t.Fatalf("Open: %v", err)
		}
		t.Cleanup(p.Close)
		pgtest.EmptyAnnouncements(t, u)
		return p
	})
}

func TestPostgresSatisfiesShareContract(t *testing.T) {
	pgtest.SchemaURL(t) // skips without TEST_DATABASE_URL, before any subtest
	storetest.RunShares(t, func(t *testing.T) store.ShareStore {
		p, err := store.Open(context.Background(), pgtest.SchemaURL(t))
		if err != nil {
			t.Fatalf("Open: %v", err)
		}
		t.Cleanup(p.Close)
		return p
	})
}

func TestPostgresSatisfiesMinBuildContract(t *testing.T) {
	pgtest.SchemaURL(t) // skips without TEST_DATABASE_URL, before any subtest
	storetest.RunMinBuilds(t, func(t *testing.T) store.MinBuildStore {
		p, err := store.Open(context.Background(), pgtest.SchemaURL(t))
		if err != nil {
			t.Fatalf("Open: %v", err)
		}
		t.Cleanup(p.Close)
		return p
	})
}

func TestPostgresSatisfiesLoginMailContract(t *testing.T) {
	pgtest.SchemaURL(t) // skips without TEST_DATABASE_URL, before any subtest
	storetest.RunLoginMail(t, func(t *testing.T) storetest.LoginMailFixture {
		p, err := store.Open(context.Background(), pgtest.SchemaURL(t))
		if err != nil {
			t.Fatalf("Open: %v", err)
		}
		t.Cleanup(p.Close)
		return p
	})
}
