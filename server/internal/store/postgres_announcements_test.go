package store

import (
	"context"
	"errors"
	"io/fs"
	"strings"
	"testing"
	"testing/fstest"
	"time"

	"blackholecast/server/internal/store/pgtest"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

// admin.announcements has the shape migration 0022 documents.
func TestAnnouncementsTableShape(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	rows, err := p.pool.Query(ctx, `SELECT column_name, data_type, is_nullable FROM information_schema.columns
		WHERE table_schema = 'admin' AND table_name = 'announcements' ORDER BY ordinal_position`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var got []string
	for rows.Next() {
		var n, ty, null string
		if err := rows.Scan(&n, &ty, &null); err != nil {
			t.Fatal(err)
		}
		got = append(got, n+"/"+ty+"/"+null)
	}
	want := "id/text/NO kind/text/NO critical/boolean/NO starts_at/timestamp with time zone/NO ends_at/timestamp with time zone/NO " +
		"title_en/text/NO body_en/text/NO title_es/text/YES body_es/text/YES title_ca/text/YES body_ca/text/YES " +
		"link/text/YES platforms/ARRAY/NO min_build/integer/YES max_build/integer/YES languages/ARRAY/NO " +
		"created_at/timestamp with time zone/NO updated_at/timestamp with time zone/NO"
	if strings.Join(got, " ") != want {
		t.Errorf("columns:\n got %s\nwant %s", strings.Join(got, " "), want)
	}
	var pk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid = 'admin.announcements'::regclass AND contype = 'p'`).Scan(&pk); err != nil || pk != "PRIMARY KEY (id)" {
		t.Errorf("primary key = %q, %v", pk, err)
	}
	// Segregated from the app: no foreign key to any app table.
	var fks int
	if err := p.pool.QueryRow(ctx, `SELECT count(*) FROM pg_constraint WHERE conrelid = 'admin.announcements'::regclass AND contype = 'f'`).Scan(&fks); err != nil || fks != 0 {
		t.Errorf("foreign keys = %d, %v", fks, err)
	}
}

// The database refuses a row that Validate would refuse (defence in depth: the
// Go validation runs first).
func TestAnnouncementsTableConstraints(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	pgtest.EmptyAnnouncements(t, p.pool.Config().ConnString())
	const ins = `INSERT INTO admin.announcements (id, kind, starts_at, ends_at, title_en, body_en, title_es, body_es, link, platforms, min_build, max_build, languages, created_at, updated_at)
		VALUES ($1, $2, '2026-12-20T10:00:00Z', $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, now(), now())`
	ok := []any{"maint-1", "maintenance", time.Date(2026, 12, 20, 11, 0, 0, 0, time.UTC), "Title", "Body", nil, nil, nil, []string{}, nil, nil, []string{}}
	if _, err := p.pool.Exec(ctx, ins, ok...); err != nil {
		t.Fatalf("valid row: %v", err)
	}
	with := func(i int, v any) []any {
		a := append([]any(nil), ok...)
		a[i] = v
		return a
	}
	// withID gives the row a fresh id; extra is optional (index, value) pairs.
	withID := func(args []any, extra ...any) []any {
		args[0] = "maint-2"
		for i := 0; i+1 < len(extra); i += 2 {
			args[extra[i].(int)] = extra[i+1]
		}
		return args
	}
	for name, args := range map[string][]any{
		"duplicate id":        ok,
		"upper-case id":       with(0, "Maint"),
		"id with a space":     with(0, "a b"),
		"id over 64":          with(0, strings.Repeat("a", 65)),
		"unknown kind":        withID(with(1, "promo")),
		"end equals start":    withID(with(2, time.Date(2026, 12, 20, 10, 0, 0, 0, time.UTC))),
		"end before start":    withID(with(2, time.Date(2026, 12, 20, 9, 0, 0, 0, time.UTC))),
		"empty title":         withID(with(3, "")),
		"title over 80":       withID(with(3, strings.Repeat("é", 81))),
		"body over 500":       withID(with(4, strings.Repeat("é", 501))),
		"Spanish title only":  withID(with(5, "Hola")),
		"Spanish body only":   withID(with(6, "Hola")),
		"http link":           withID(with(7, "http://example.com/")),
		"unknown platform":    withID(with(8, []string{"web"})),
		"min build 0":         withID(with(9, 0)),
		"min above max":       withID(with(10, 5), 9, 6),
		"upper-case language": withID(with(11, []string{"EN"})),
	} {
		if _, err := p.pool.Exec(ctx, ins, args...); err == nil {
			t.Errorf("%s: row accepted", name)
		}
	}
}

// Whatever Validate refuses, the table refuses too (SQLSTATE 23514, a check
// violation): until the backoffice exists, SQL is a publishing path.
func TestAnnouncementsTableRefusesWhatValidateRefuses(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	pgtest.EmptyAnnouncements(t, p.pool.Config().ConnString())
	const ins = `INSERT INTO admin.announcements (id, kind, starts_at, ends_at, title_en, body_en, title_es, body_es, link, platforms, languages, created_at, updated_at)
		VALUES ('x', 'info', '2026-12-20T10:00:00Z', '2026-12-20T11:00:00Z', $1, $2, $3, $4, $5, $6, $7, now(), now())`
	ok := []any{"Title", "Body", nil, nil, nil, []string{}, []string{}}
	with := func(i int, v any) []any {
		a := append([]any(nil), ok...)
		a[i] = v
		return a
	}
	cases := map[string][]any{
		"link with a bad escape":              with(4, "https://example.com/%zz"),
		"link with a truncated escape":        with(4, "https://example.com/%4"),
		"link with a space":                   with(4, "https://example.com/a b"),
		"link with credentials":               with(4, "https://u:p@example.com/"),
		"link with credentials in path query": with(4, "https://user@example.com/"),
		"link without a host":                 with(4, "https:///x"),
		"duplicate platform":                  with(5, []string{"ios", "ios"}),
		"whitespace-only title":               with(0, "   "),
		"whitespace-only body":                with(1, " \t\n"),
		"whitespace-only Spanish":             {"T", "B", " ", " ", nil, []string{}, []string{}},
		"one language with a comma":           with(6, []string{"en,es"}),
		"duplicate language":                  with(6, []string{"en", "en"}),
		"long language":                       with(6, []string{"english"}),
	}
	for name, args := range cases {
		_, err := p.pool.Exec(ctx, ins, args...)
		var pg *pgconn.PgError
		if !errors.As(err, &pg) || pg.Code != "23514" {
			t.Errorf("%s: err = %v, want SQLSTATE 23514", name, err)
		}
		p.pool.Exec(ctx, "DELETE FROM admin.announcements") //nolint:errcheck // an accepted row must not hide the next case
	}
	// And what Validate accepts, the table accepts.
	for name, args := range map[string][]any{
		"upper-case scheme":            with(4, "HTTPS://example.com/status"),
		"no-break space between words": with(0, "Sync\u00a0paused"),
		"Catalan text":                 with(1, "L'àvia ja està aquí"),
		"escaped link":                 with(4, "https://example.com/a%20b?q=%C3%A9#frag"),
		"all platforms and languages":  {"T", "B", nil, nil, nil, []string{"ios", "android", "macos", "windows", "linux"}, []string{"en", "es", "ca"}},
	} {
		if _, err := p.pool.Exec(ctx, ins, args...); err != nil {
			t.Errorf("%s: %v", name, err)
		}
		if _, err := p.pool.Exec(ctx, "DELETE FROM admin.announcements"); err != nil {
			t.Fatal(err)
		}
	}
}

// Migration 0022 (announcements) only adds a schema and a table: rows of the
// existing tables that exist before it come out byte for byte the same, their
// definitions do not change, the statements of the previous binary (which do
// not know the schema) still work, and the new table accepts a row.
func TestMigration0022KeepsExistingTables(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	old := fstest.MapFS{}
	for _, name := range wantVersions[:21] {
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
	for _, q := range []string{
		`INSERT INTO sync_cursors (user_id, last_seq) VALUES ($1, 5)`,
		`INSERT INTO sync_subscriptions (user_id, feed_url, title, added_at, removed, updated_at, device_id, seq) VALUES ($1, 'https://a.example/rss', 'A', 1, false, 1000, 'phone', 1)`,
		`INSERT INTO sync_radio_favourites (user_id, station_id, name, stream_url, languages, hls, position, removed, updated_at, device_id, seq) VALUES ($1, 'curated:rac1', 'RAC1', 'https://r.example/live', '{ca}', false, 0, false, 1, 'd', 2)`,
	} {
		if _, err := pool.Exec(ctx, q, id); err != nil {
			t.Fatal(err)
		}
	}
	existing := []string{"users", "sync_cursors", "sync_subscriptions", "sync_radio_favourites"}
	rowsOf := func(pl *pgxpool.Pool) string {
		var out []string
		for _, table := range existing {
			rows, err := pl.Query(ctx, "SELECT t::text FROM "+table+" t ORDER BY 1")
			if err != nil {
				t.Fatal(err)
			}
			for rows.Next() {
				var s string
				if err := rows.Scan(&s); err != nil {
					t.Fatal(err)
				}
				out = append(out, table+" "+s)
			}
			rows.Close()
		}
		return strings.Join(out, "\n")
	}
	before := rowsOf(pool)
	shapes := map[string]string{}
	for _, table := range existing {
		shapes[table] = tableShape(t, &Postgres{pool: pool}, table)
	}
	pool.Close()

	p, err := Open(ctx, u)
	if err != nil {
		t.Fatalf("Open on a database at 0021: %v", err)
	}
	defer p.Close()
	if after := rowsOf(p.pool); after != before || strings.Count(before, "\n") != len(existing)-1 {
		t.Errorf("rows changed by 0022:\nbefore %s\nafter  %s", before, after)
	}
	for _, table := range existing {
		if got := tableShape(t, p, table); got != shapes[table] {
			t.Errorf("%s columns changed: %s, was %s", table, got, shapes[table])
		}
	}
	pgtest.EmptyAnnouncements(t, u)
	if _, err := p.pool.Exec(ctx, `INSERT INTO sync_subscriptions (user_id, feed_url, title, added_at, removed, updated_at, device_id, seq) VALUES ($1, 'https://b.example/rss', 'B', 1, false, 2000, 'phone', 3)`, id); err != nil {
		t.Errorf("insert after the migration: %v", err)
	}
	if err := p.CreateAnnouncement(ctx, validAnnouncement(), validAnnouncement().StartsAt); err != nil {
		t.Errorf("announcement refused: %v", err)
	}
	pgtest.EmptyAnnouncements(t, u)
}

// Validate and the table give the same verdict on links and texts, byte for
// byte: no locale, no Unicode table that Go and Postgres might read differently.
func TestAnnouncementsValidateAndTheTableAgree(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	pgtest.EmptyAnnouncements(t, p.pool.Config().ConnString())
	const ins = `INSERT INTO admin.announcements (id, kind, starts_at, ends_at, title_en, body_en, link, created_at, updated_at)
		VALUES ('x', 'info', '2026-12-20T10:00:00Z', '2026-12-20T11:00:00Z', $1, 'Body', $2, now(), now())`
	check := func(name, title string, link *string, want bool) {
		t.Helper()
		a := validAnnouncement()
		a.Texts.EN.Title, a.Link = title, link
		goOK := a.Validate() == nil
		_, err := p.pool.Exec(ctx, ins, title, link)
		sqlOK := err == nil
		p.pool.Exec(ctx, "DELETE FROM admin.announcements") //nolint:errcheck
		if goOK != want || sqlOK != want {
			t.Errorf("%s: Validate accepts = %v, table accepts = %v (%v), want %v", name, goOK, sqlOK, err, want)
		}
	}
	for name, c := range map[string]struct {
		link string
		ok   bool
	}{
		"plain":                    {"https://example.com/status", true},
		"upper-case scheme":        {"HTTPS://example.com/status", true},
		"mixed-case scheme":        {"hTtPs://example.com/", true},
		"host only":                {"https://example.com", true},
		"port":                     {"https://example.com:8443/x", true},
		"port of five digits":      {"https://example.com:65535", true},
		"query and fragment":       {"https://example.com/a?b=c&d=e#f", true},
		"query without a path":     {"https://example.com?x=1", true},
		"escapes":                  {"https://example.com/a%20b%C3%A9", true},
		"IPv6 literal":             {"https://[::1]/status", true},
		"IPv6 literal with a port": {"https://[2606:4700:4700::1111]:443/dns-query", true},
		"IPv4-mapped IPv6":         {"https://[::ffff:192.0.2.1]/", true},
		"empty brackets":           {"https://[]/x", false},
		"unclosed bracket":         {"https://[::1/x", false},
		"non-hex in brackets":      {"https://[::g]/x", false},
		"credentials before IPv6":  {"https://u@[::1]/x", false},
		"NUL in the link":          {"https://example.com/a\x00b", false},
		"at sign in the path":      {"https://example.com/@user", true},
		"http":                     {"http://example.com/", false},
		"no scheme":                {"example.com/x", false},
		"no host":                  {"https:///x", false},
		"port only":                {"https://:80/x", false},
		"malformed port":           {"https://example.com:bad/status", false},
		"empty port":               {"https://example.com:/x", false},
		"port of six digits":       {"https://example.com:123456/x", false},
		"credentials":              {"https://u:p@example.com/", false},
		"user only":                {"https://user@example.com/", false},
		"em space in the path":     {"https://example.com/avant\u2003despr\u00e9s", false},
		"accent in the path":       {"https://example.com/despr\u00e9s", false},
		"accent in the host":       {"https://ex\u00e4mple.com/", false},
		"space":                    {"https://example.com/a b", false},
		"tab":                      {"https://example.com/a\tb", false},
		"control character":        {"https://example.com/a\x01b", false},
		"bad escape":               {"https://example.com/%zz", false},
		"truncated escape":         {"https://example.com/%4", false},
		"bare percent in the host": {"https://exa%mple.com/", false},
		"backslash":                {"https://example.com/a\\b", false},
		"double quote":             {"https://example.com/a\"b", false},
		"angle bracket":            {"https://example.com/<a>", false},
		"empty":                    {"", false},
	} {
		check("link "+name, "Title", &c.link, c.ok)
	}
	for name, c := range map[string]struct {
		title string
		ok    bool
	}{
		"plain":                  {"Maintenance", true},
		"Catalan":                {"L'àvia ja està aquí: manteniment", true},
		"Spanish":                {"Mantenimiento programado ¿qué hacer?", true},
		"no-break space inside":  {"Sync\u00a0paused", true},
		"em space inside":        {"Sync\u2003paused", true},
		"one letter among space": {"\u00a0\u2003a\u3000", true},
		"NUL inside":             {"visible\u0000title", false},
		"empty":                  {"", false},
		"spaces":                 {"   ", false},
		"tab and newline":        {"\t\n\r\f\v", false},
		"no-break space only":    {"\u00a0", false},
		"next line only":         {"\u0085", false},
		"ogham space only":       {"\u1680", false},
		"en quad to hair space":  {"\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a", false},
		"line separators only":   {"\u2028\u2029", false},
		"narrow and medium":      {"\u202f\u205f", false},
		"ideographic space only": {"\u3000", false},
		"zero-width space only":  {"\u200b", true}, // not in the list: neither side calls it white space
		"81 characters":          {strings.Repeat("é", 81), false},
		"80 characters":          {strings.Repeat("é", 80), true},
	} {
		check("title "+name, c.title, nil, c.ok)
	}
}
