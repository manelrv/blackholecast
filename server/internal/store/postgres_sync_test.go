package store

import (
	"context"
	"errors"
	"io/fs"
	"math/rand"
	"strings"
	"testing"
	"testing/fstest"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

var syncTables = []string{"sync_cursors", "sync_subscriptions", "sync_episode_states", "sync_queues", "sync_settings"}

func syncUser(t *testing.T, p *Postgres, email string) string {
	t.Helper()
	var id string
	if err := p.pool.QueryRow(context.Background(),
		"INSERT INTO users (email, created_at) VALUES ($1, now()) RETURNING id", email).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func countRows(t *testing.T, p *Postgres, table, user string) int {
	t.Helper()
	var n int
	if err := p.pool.QueryRow(context.Background(), "SELECT count(*) FROM "+table+" WHERE user_id = $1", user).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func fullSync(p *Postgres, user string) SyncParams {
	st := SyncStamp{UpdatedAt: 1, DeviceID: "d"}
	return SyncParams{UserID: user, Now: time.UnixMilli(1000), Limit: SyncPageSize, Changes: SyncChanges{
		Subscriptions: []SyncSubscription{{FeedURL: "https://f.example/rss", Title: "t", SyncStamp: st}},
		EpisodeStates: []SyncEpisodeState{{FeedURL: "https://f.example/rss", GUID: "g", SyncStamp: st}},
		Queue:         &SyncQueue{Items: []SyncQueueEntry{{FeedURL: "https://f.example/rss", GUID: "g"}}, SyncStamp: st},
		Settings:      []SyncSetting{{Key: "playback_speed", Value: []byte("1.5"), SyncStamp: st}},
	}}
}

func TestSyncRowsGoWithTheUser(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	a, b := syncUser(t, p, "a@example.com"), syncUser(t, p, "b@example.com")
	for _, id := range []string{a, b} {
		if _, err := p.Sync(ctx, fullSync(p, id)); err != nil {
			t.Fatal(err)
		}
	}
	for _, table := range syncTables {
		if countRows(t, p, table, a) != countRows(t, p, table, b) || countRows(t, p, table, a) != 1 {
			t.Fatalf("%s: rows a=%d b=%d, want 1 each", table, countRows(t, p, table, a), countRows(t, p, table, b))
		}
	}
	if err := p.DeleteUser(ctx, a); err != nil {
		t.Fatal(err)
	}
	for _, table := range syncTables {
		if n := countRows(t, p, table, a); n != 0 {
			t.Errorf("%s: %d rows of the deleted user remain", table, n)
		}
		if n := countRows(t, p, table, b); n != 1 {
			t.Errorf("%s: the other user has %d rows, want 1", table, n)
		}
	}
}

func TestSyncRefusedCursorLeavesNoRows(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	in := fullSync(p, u)
	in.Cursor = 5
	if _, err := p.Sync(context.Background(), in); !errors.Is(err, ErrInvalidCursor) {
		t.Fatalf("err = %v, want ErrInvalidCursor", err)
	}
	for _, table := range syncTables {
		if n := countRows(t, p, table, u); n != 0 {
			t.Errorf("%s: %d rows after a refused request", table, n)
		}
	}
}

// The primary key of an episode state holds the feed URL and the GUID; the
// btree row limit is about 2.7 kB, so the API caps both together at 2500 bytes.
// Incompressible text of exactly that size must be storable.
func TestSyncStoresTheLargestKeyTheAPIAllows(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	rnd := rand.New(rand.NewSource(1))
	text := func(n int) string {
		const alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
		var sb strings.Builder
		for i := 0; i < n; i++ {
			sb.WriteByte(alphabet[rnd.Intn(len(alphabet))])
		}
		return sb.String()
	}
	url := "https://" + text(2048-len("https://"))
	in := SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: 10, Changes: SyncChanges{
		EpisodeStates: []SyncEpisodeState{{FeedURL: url, GUID: text(2500 - len(url)), SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}}},
		Subscriptions: []SyncSubscription{{FeedURL: url, Title: text(512), SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}}},
	}}
	r, err := p.Sync(context.Background(), in)
	if err != nil || len(r.Changes) != 2 {
		t.Fatalf("Sync = %d changes, %v", len(r.Changes), err)
	}
}

// 0004 applies on top of a database that already holds accounts.
func TestMigration0004KeepsExistingAccounts(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	old := fstest.MapFS{}
	for _, name := range []string{"0001_accounts", "0002_login_code_reservation", "0003_refresh_grace"} {
		data, err := fs.ReadFile(migrationFiles, "migrations/"+name+".sql")
		if err != nil {
			t.Fatal(err)
		}
		old["migrations/"+name+".sql"] = &fstest.MapFile{Data: data}
	}
	if err := migrate(ctx, pool, old, "migrations"); err != nil {
		t.Fatal(err)
	}
	var id string
	if err := pool.QueryRow(ctx, "INSERT INTO users (email, created_at) VALUES ('old@example.com', now()) RETURNING id").Scan(&id); err != nil {
		t.Fatal(err)
	}
	pool.Close()

	p, err := Open(ctx, u)
	if err != nil {
		t.Fatalf("Open on a database at 0003: %v", err)
	}
	defer p.Close()
	got, err := p.GetUser(ctx, id)
	if err != nil || got.Email != "old@example.com" {
		t.Fatalf("existing user = %+v, %v", got, err)
	}
	if _, err := p.Sync(ctx, fullSync(p, id)); err != nil {
		t.Fatalf("Sync for an account that predates 0004: %v", err)
	}
}
