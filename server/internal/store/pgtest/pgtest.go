// Package pgtest gives Postgres-backed tests an isolated schema.
package pgtest

import (
	"context"
	"fmt"
	"net/url"
	"os"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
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

// announcementsLockKey is the Postgres advisory lock every test that uses
// admin.announcements holds, in any package.
const announcementsLockKey = 5304_2201

var (
	annMu   sync.Mutex
	annHeld bool // this process holds the lock (its tests on that table run one at a time)
)

// EmptyAnnouncements empties admin.announcements. That table lives in the
// admin schema, which every test schema shares (the announcements are kept
// apart from the app's tables), so a test that uses announcements starts by
// calling this, after the migrations ran (store.Open). The first call of a
// test also takes a session-level advisory lock on a connection of its own and
// keeps it until the test ends (t.Cleanup), so tests of different packages,
// which go test runs in parallel, never see each other's rows. Within a
// package those tests must not be parallel: a call made while this process
// already holds the lock (a second call in the same test, or in a subtest of
// the test that holds it) joins that hold.
func EmptyAnnouncements(t *testing.T, url string) {
	t.Helper()
	ctx := context.Background()
	annMu.Lock()
	if !annHeld {
		conn, err := pgx.Connect(ctx, url)
		if err != nil {
			annMu.Unlock()
			t.Fatal("cannot connect to the test database")
		}
		if _, err := conn.Exec(ctx, "SELECT pg_advisory_lock($1)", announcementsLockKey); err != nil {
			conn.Close(ctx)
			annMu.Unlock()
			t.Fatalf("lock admin.announcements: %v", err)
		}
		annHeld = true
		t.Cleanup(func() {
			conn.Close(context.Background()) // ends the session, which releases the lock
			annMu.Lock()
			annHeld = false
			annMu.Unlock()
		})
	}
	annMu.Unlock()
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatal("cannot connect to the test database")
	}
	defer pool.Close()
	if _, err := pool.Exec(ctx, "TRUNCATE admin.announcements"); err != nil {
		t.Fatalf("empty admin.announcements: %v", err)
	}
}
