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
