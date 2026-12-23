package store

import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"net"
	"net/url"
	"os"
	"strings"
	"sync"
	"syscall"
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

var wantVersions = []string{"0001_accounts", "0002_login_code_reservation", "0003_refresh_grace", "0004_sync", "0005_podcast_settings", "0006_history", "0007_listening_stats", "0008_episode_archived", "0009_episode_archive", "0010_smart_lists", "0011_drop_unused", "0012_bookmarks", "0013_podcast_settings_effects", "0014_listening_stats_trim", "0015_folders", "0016_podcast_folders", "0017_podcast_settings_sponsor", "0018_generated_transcripts", "0019_auto_transcribe", "0020_episode_sort", "0021_radio_favourites", "0022_announcements", "0023_shares", "0024_share_duration", "0025_share_tint", "0026_app_build_limits", "0027_share_takedowns", "0028_share_settings", "0029_login_mail_budget"}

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

func TestExplicitPoolMaxConnsDecision(t *testing.T) {
	cases := map[string]bool{
		"postgres://u:p@h/db":                                      false,
		"postgres://u:p@h/db?pool_max_conns=3":                     true,
		"postgres://u:p@h/db?sslmode=disable&pool_max_conns=3":     true,
		"postgresql://u:p@h/db?pool%5Fmax%5Fconns=3":               true,  // encoded key
		"postgres://u:p@h/db?pool_max_conns":                       true,  // key present (pgx rejects the value later)
		"postgres://u:pool_max_conns=7@h/db":                       false, // text in the password
		"postgres://u:a%26pool_max_conns%3D7@h/db?sslmode=disable": false,
		"postgres://u:p@h/db?application_name=pool_max_conns=3":    false, // text in another value
		"postgres://u:p@h/db?x=1&pool_max_conns=":                  true,
		"host=h user=u dbname=db":                                  false,
		"host=h user=u pool_max_conns=3":                           true,
		"pool_max_conns = 3 host=h":                                true,
		"host=h pool_max_conns='3'":                                true,
		"host=h password='x pool_max_conns=7'":                     false,
		`host=h password='it\'s pool_max_conns=7' user=u`:          false,
		`host=h password=pool_max_conns=7`:                         false, // the value itself, unquoted
		"host=h application_name='a b' pool_max_conns=2":           true,
	}
	for in, want := range cases {
		if got := hasExplicitPoolMaxConns(in); got != want {
			t.Errorf("hasExplicitPoolMaxConns(%q) = %v, want %v", in, got, want)
		}
	}
}

func TestOpenPoolSizeDefaultAndExplicitForms(t *testing.T) {
	base := newSchema(t)
	u, err := url.Parse(base)
	if err != nil {
		t.Fatal(err)
	}
	pw, _ := u.User.Password()
	dsn := func(extra string) string {
		return "host=" + u.Hostname() + " port=" + u.Port() + " user=" + u.User.Username() + " password='" + pw +
			"' dbname=" + strings.TrimPrefix(u.Path, "/") + " sslmode=disable search_path=" + u.Query().Get("search_path") + extra
	}
	for name, tc := range map[string]struct {
		url  string
		want int32
	}{
		"default":             {base, 10},
		"encoded URL key":     {base + "&pool%5Fmax%5Fconns=2", 2},
		"keyword DSN":         {dsn(" pool_max_conns=3"), 3},
		"keyword DSN, quoted": {dsn(" pool_max_conns='4'"), 4},
		"keyword DSN default": {dsn(""), 10},
	} {
		t.Run(name, func(t *testing.T) {
			p, err := Open(context.Background(), tc.url)
			if err != nil {
				t.Fatal(err)
			}
			defer p.Close()
			if got := p.pool.Config().MaxConns; got != tc.want {
				t.Errorf("MaxConns = %d, want %d", got, tc.want)
			}
		})
	}
}

func TestReasonCategoriesLeakNothing(t *testing.T) {
	for name, tc := range map[string]struct {
		err  error
		want string
	}{
		"dns":          {fmt.Errorf("failed to connect to `host=secret-db.internal user=bob`: %w", &net.DNSError{Err: "no such host", Name: "secret-db.internal"}), "dns lookup failed"},
		"refused":      {fmt.Errorf("dial secret-db.internal: %w", &net.OpError{Op: "dial", Net: "tcp", Addr: &net.TCPAddr{IP: net.ParseIP("10.1.2.3"), Port: 5432}, Err: os.NewSyscallError("connect", syscall.ECONNREFUSED)}), "connection refused"},
		"tls":          {fmt.Errorf("tls error for secret-db.internal: %w", x509.UnknownAuthorityError{}), "tls failure"},
		"tls hostname": {fmt.Errorf("x: %w", x509.HostnameError{Host: "secret-db.internal"}), "tls failure"},
		"tls record":   {fmt.Errorf("x: %w", tls.RecordHeaderError{Msg: "secret-db.internal"}), "tls failure"},
		"other":        {errors.New("password authentication failed for user bob"), "connection or protocol error"},
		"timeout":      {context.DeadlineExceeded, "timeout"},
	} {
		t.Run(name, func(t *testing.T) {
			got := reason(tc.err)
			if got != tc.want {
				t.Errorf("reason = %q, want %q", got, tc.want)
			}
			for _, leak := range []string{"secret-db", "bob", "10.1.2.3", "5432"} {
				if strings.Contains(got, leak) {
					t.Errorf("reason leaks %q: %q", leak, got)
				}
			}
		})
	}
}

func TestOpenUnreachableNamesTheCategoryOnly(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, err := Open(ctx, "postgres://bob:pw@127.0.0.1:1/db?connect_timeout=1")
	if err == nil || !strings.Contains(err.Error(), "connection refused") {
		t.Fatalf("err = %v, want category connection refused", err)
	}
	if s := err.Error(); strings.Contains(s, "127.0.0.1") || strings.Contains(s, "bob") || strings.Contains(s, "pw") {
		t.Errorf("error leaks details: %q", s)
	}
}

// Delete vs sign-in for one email: both take the per-email lock first, so they
// serialize instead of deadlocking (40P01) on the user row and the code row.
func TestDeleteUserVersusSignInDoesNotDeadlock(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	now := time.Now()
	lim := RateLimit{Max: 1000, Window: time.Hour}
	const email = "race@example.com"
	reserve := func(code string) {
		t.Helper()
		salt := []byte("salt-" + code)
		id, err := p.ReserveLoginCode(ctx, NewLoginCode{Email: email, Salt: salt, Hash: sha(string(salt) + code), Now: now, Expires: now.Add(10 * time.Minute)}, lim)
		if err == nil {
			err = p.ActivateLoginCode(ctx, id)
		}
		if err != nil {
			t.Fatal(err)
		}
	}
	tokens := func(n string) Tokens {
		return Tokens{AccessHash: sha("a" + n), AccessExpires: now.Add(time.Hour), RefreshHash: sha("r" + n), RefreshExpires: now.Add(24 * time.Hour)}
	}
	signIn := func(code, n string) (User, error) {
		return p.SignIn(ctx, SignInParams{Email: email, MaxAttempts: 5, DeviceName: "d", Now: now, Tokens: tokens(n),
			Check: func(salt, h []byte) bool { return string(h) == string(sha(string(salt)+code)) }})
	}
	for i := 0; i < 15; i++ {
		n := fmt.Sprint(i)
		reserve("111111")
		u, err := signIn("111111", n+"-first")
		if err != nil {
			t.Fatal(err)
		}
		reserve("222222") // a pending code for the email: SignIn locks this row
		var wg sync.WaitGroup
		var delErr, inErr error
		start := make(chan struct{})
		wg.Add(2)
		go func() { defer wg.Done(); <-start; delErr = p.DeleteUser(ctx, u.ID) }()
		go func() { defer wg.Done(); <-start; _, inErr = signIn("222222", n+"-second") }()
		close(start)
		wg.Wait()
		if delErr != nil && !errors.Is(delErr, ErrNotFound) {
			t.Fatalf("round %d: DeleteUser: %v", i, delErr)
		}
		if inErr != nil && !errors.Is(inErr, ErrInvalidCode) {
			t.Fatalf("round %d: SignIn: %v", i, inErr)
		}
		// Whatever the order, the next round starts clean.
		if _, err := p.pool.Exec(ctx, "DELETE FROM users WHERE email = $1", email); err != nil {
			t.Fatal(err)
		}
	}
}

// The per-email lock only serializes if the count runs after it sees the other
// transaction's insert: that needs READ COMMITTED whatever the database default.
func TestReserveLoginCodeIgnoresTheDatabaseDefaultIsolation(t *testing.T) {
	u := newSchema(t)
	for _, level := range []string{"repeatable read", "serializable"} {
		t.Run(level, func(t *testing.T) {
			p, err := Open(context.Background(), u+"&default_transaction_isolation="+strings.ReplaceAll(level, " ", "%20"))
			if err != nil {
				t.Fatal(err)
			}
			defer p.Close()
			ctx := context.Background()
			email := "iso-" + strings.ReplaceAll(level, " ", "-") + "@example.com"
			now := time.Now()
			lim := RateLimit{Max: 5, Window: time.Hour}
			var wg sync.WaitGroup
			errs := make(chan error, 12)
			start := make(chan struct{})
			for i := 0; i < 12; i++ {
				wg.Add(1)
				go func() {
					defer wg.Done()
					<-start
					_, err := p.ReserveLoginCode(ctx, NewLoginCode{Email: email, Salt: make([]byte, 16), Hash: make([]byte, 32), Now: now, Expires: now.Add(time.Minute)}, lim)
					errs <- err
				}()
			}
			close(start)
			wg.Wait()
			close(errs)
			ok, limited := 0, 0
			for err := range errs {
				var rl *RateLimitedError
				switch {
				case err == nil:
					ok++
				case errors.As(err, &rl):
					limited++
				default:
					t.Errorf("unexpected error: %v", err)
				}
			}
			if ok != 5 || limited != 7 {
				t.Errorf("reserved %d, limited %d; want exactly 5 and 7 (the limit must hold)", ok, limited)
			}
			var iso string
			p.pool.QueryRow(ctx, "SHOW default_transaction_isolation").Scan(&iso)
			if iso != level {
				t.Fatalf("test setup: default isolation = %q, want %q", iso, level)
			}
		})
	}
}

func sha(s string) []byte { h := sha256.Sum256([]byte(s)); return h[:] }

func TestPingTellsWhetherTheDatabaseAnswers(t *testing.T) {
	p := openSchema(t)
	if err := p.Ping(context.Background()); err != nil {
		t.Fatalf("Ping on an open store = %v, want nil", err)
	}
	p.Close()
	if err := p.Ping(context.Background()); err == nil {
		t.Fatal("Ping on a closed store = nil, want an error")
	}
}

func TestDatabaseSizeIsThePostgresDatabaseSize(t *testing.T) {
	p := openSchema(t)
	n, err := p.DatabaseSize(context.Background())
	if err != nil || n <= 0 {
		t.Fatalf("DatabaseSize = %d, %v; want a positive size", n, err)
	}
}
