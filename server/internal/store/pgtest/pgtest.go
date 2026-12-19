// Package pgtest gives Postgres-backed tests an isolated schema.
package pgtest

import (
	"context"
	"fmt"
	"net/url"
	"os"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

var seq atomic.Int64

// SchemaURL skips the test unless TEST_DATABASE_URL is set (a disposable
// Postgres: the CI service container, or locally `docker run postgres:17`),
// then creates an empty schema and returns a connection URL whose search_path
// is that schema. The schema is dropped when the test ends.
func SchemaURL(t *testing.T) string {
	t.Helper()
	base := os.Getenv("TEST_DATABASE_URL")
	if base == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	admin, err := pgxpool.New(ctx, base)
	if err != nil {
		t.Fatal("cannot connect to TEST_DATABASE_URL")
	}
	name := fmt.Sprintf("t_%d_%d", time.Now().UnixNano(), seq.Add(1))
	if _, err := admin.Exec(ctx, "CREATE SCHEMA "+name); err != nil {
		t.Fatalf("create schema: %v", err)
	}
	t.Cleanup(func() {
		admin.Exec(context.Background(), "DROP SCHEMA "+name+" CASCADE")
		admin.Close()
	})
	u, err := url.Parse(base)
	if err != nil {
		t.Fatal("TEST_DATABASE_URL must be a postgres:// URL")
	}
	q := u.Query()
	q.Set("search_path", name)
	u.RawQuery = q.Encode()
	return u.String()
}

// EmptyAnnouncements empties admin.announcements. That table lives in the
// admin schema, which every test schema shares (the announcements are kept
// apart from the app's tables), so a test that reads announcements starts by
// emptying it. Call it after the migrations ran (store.Open). Only one
// Postgres-backed package may use that table at a time, and not from parallel
// tests: go test runs packages in parallel, so before a second package or a
// t.Parallel test uses admin.announcements, guard the fixtures with a Postgres
// advisory lock (pg_advisory_lock) taken in the test and released at its end.
func EmptyAnnouncements(t *testing.T, url string) {
	t.Helper()
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatal("cannot connect to the test database")
	}
	defer pool.Close()
	if _, err := pool.Exec(ctx, "TRUNCATE admin.announcements"); err != nil {
		t.Fatalf("empty admin.announcements: %v", err)
	}
}
