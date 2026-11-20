package store

import (
	"context"
	"strings"
	"sync"
	"testing"
	"testing/fstest"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"blackholecast/server/internal/store/pgtest"
)

func newSchema(t *testing.T) string { return pgtest.SchemaURL(t) }

func openSchema(t *testing.T) *Postgres {
	t.Helper()
	p, err := Open(context.Background(), newSchema(t))
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	t.Cleanup(p.Close)
	return p
}

var wantVersions = []string{"0001_accounts", "0002_login_code_reservation"}

func versions(t *testing.T, p *Postgres) map[string]time.Time {
	t.Helper()
	rows, err := p.pool.Query(context.Background(), "SELECT version, applied_at FROM schema_migrations")
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	got := map[string]time.Time{}
	for rows.Next() {
		var v string
		var at time.Time
		if err := rows.Scan(&v, &at); err != nil {
			t.Fatal(err)
		}
		got[v] = at
	}
	return got
}

func TestMigrationsAreIdempotent(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	p1, err := Open(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer p1.Close()
	first := versions(t, p1)
	if len(first) != len(wantVersions) {
		t.Fatalf("applied = %v, want exactly %v", first, wantVersions)
	}
	for _, v := range wantVersions {
		if _, ok := first[v]; !ok {
			t.Fatalf("applied = %v, want exactly %v", first, wantVersions)
		}
	}
	p2, err := Open(ctx, u) // a second start-up
	if err != nil {
		t.Fatalf("second Open: %v", err)
	}
	defer p2.Close()
	second := versions(t, p2)
	if len(second) != len(first) {
		t.Errorf("second run changed the history: %v -> %v", first, second)
	}
	for v, at := range first {
		if !second[v].Equal(at) {
			t.Errorf("second run re-applied %s: %v -> %v", v, at, second[v])
		}
	}
}

func TestConcurrentMigrationsApplyOnce(t *testing.T) {
	u := newSchema(t)
	var wg sync.WaitGroup
	errs := make(chan error, 8)
	pools := make(chan *Postgres, 8)
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			p, err := Open(context.Background(), u)
			if err != nil {
				errs <- err
				return
			}
			pools <- p
		}()
	}
	wg.Wait()
	close(errs)
	close(pools)
	for err := range errs {
		t.Errorf("concurrent Open failed: %v", err)
	}
	var last *Postgres
	for p := range pools {
		if last != nil {
			last.Close()
		}
		last = p
	}
	if last == nil {
		t.FailNow()
	}
	defer last.Close()
	if v := versions(t, last); len(v) != len(wantVersions) {
		t.Errorf("applied = %v, want one row per migration %v", v, wantVersions)
	}
}

func TestMigrationsWaitForTheAdvisoryLock(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	holder, err := pgxpool.New(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer holder.Close()
	conn, err := holder.Acquire(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := conn.Exec(ctx, "SELECT pg_advisory_lock($1)", MigrationLockKey); err != nil {
		t.Fatal(err)
	}

	short, cancel := context.WithTimeout(ctx, 500*time.Millisecond)
	_, err = Open(short, u)
	cancel()
	if err == nil {
		t.Fatal("Open succeeded while another instance holds the migration lock")
	}
	var n int
	if err := holder.QueryRow(ctx, "SELECT count(*) FROM information_schema.tables WHERE table_schema = current_schema() AND table_name = 'users'").Scan(&n); err != nil || n != 0 {
		t.Fatalf("migration ran without the lock (users tables = %d, err %v)", n, err)
	}

	if _, err := conn.Exec(ctx, "SELECT pg_advisory_unlock($1)", MigrationLockKey); err != nil {
		t.Fatal(err)
	}
	conn.Release()
	p, err := Open(ctx, u)
	if err != nil {
		t.Fatalf("Open after the lock was released: %v", err)
	}
	p.Close()
}

func TestFailedMigrationRollsBackAndStopsTheRest(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	fsys := fstest.MapFS{
		"migrations/0001_a.sql": {Data: []byte("CREATE TABLE a (id int);")},
		"migrations/0002_b.sql": {Data: []byte("CREATE TABLE b (id int); SELECT 1/0;")},
		"migrations/0003_c.sql": {Data: []byte("CREATE TABLE c (id int);")},
	}
	err = migrate(ctx, pool, fsys, "migrations")
	if err == nil {
		t.Fatal("want an error from the failing migration")
	}
	if !strings.Contains(err.Error(), "0002_b") {
		t.Errorf("error does not name the migration: %v", err)
	}
	p := &Postgres{pool: pool}
	if v := versions(t, p); len(v) != 1 || v["0001_a"].IsZero() {
		t.Errorf("applied = %v, want only 0001_a", v)
	}
	for _, table := range []string{"b", "c"} {
		var n int
		pool.QueryRow(ctx, "SELECT count(*) FROM information_schema.tables WHERE table_schema = current_schema() AND table_name = $1", table).Scan(&n)
		if n != 0 {
			t.Errorf("table %s exists after the failed migration", table)
		}
	}
}

func TestOpenErrorsNeverLeakTheURL(t *testing.T) {
	const pw = "s3cr3t-pw-for-test"
	for name, u := range map[string]string{
		"malformed":   "postgres://user:" + pw + "@host:notaport/db",
		"unreachable": "postgres://user:" + pw + "@127.0.0.1:1/db?connect_timeout=1",
		"not a url":   "x" + pw + " y",
	} {
		t.Run(name, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			_, err := Open(ctx, u)
			if err == nil {
				t.Fatal("want an error")
			}
			if s := err.Error(); strings.Contains(s, pw) || strings.Contains(s, "127.0.0.1") || strings.Contains(s, "user") {
				t.Errorf("error leaks connection details: %q", s)
			}
		})
	}
}

func TestOpenKeepsExplicitPoolMaxConns(t *testing.T) {
	u := newSchema(t)
	sep := "?"
	if strings.Contains(u, "?") {
		sep = "&"
	}
	p, err := Open(context.Background(), u+sep+"pool_max_conns=1")
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	if got := p.pool.Config().MaxConns; got != 1 {
		t.Errorf("MaxConns = %d, want the URL's 1", got)
	}
}
