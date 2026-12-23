package store

import (
	"context"
	"fmt"
	"io/fs"
	"strings"
	"testing"
	"testing/fstest"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Migration 0029 (login email budget) only adds two tables and a column with a
// default, and fills the per-day counter from the existing codes: rows that exist before it come out the same apart from the new
// column, which is true for them (each was a reservation that sent a mail), and
// the INSERT of the previous binary, which does not name the column, still
// works and counts too.
func TestMigration0029KeepsLoginCodesAndUsers(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	old := fstest.MapFS{}
	for _, name := range wantVersions[:28] {
		data, err := fs.ReadFile(migrationFiles, "migrations/"+name+".sql")
		if err != nil {
			t.Fatal(err)
		}
		old["migrations/"+name+".sql"] = &fstest.MapFile{Data: data}
	}
	if err := migrate(ctx, pool, old, "migrations"); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`INSERT INTO users (email, created_at) VALUES ('old@example.com', now()), ('other@example.com', now())`,
		`INSERT INTO login_codes (email, salt, code_hash, created_at, expires_at, active, void) VALUES
			('old@example.com', '\x01', '\x02', now() - interval '3 hours', now() - interval '2 hours', true, true),
			('old@example.com', '\x03', '\x04', now(), now() + interval '10 minutes', true, false),
			('new@example.com', '\x05', '\x06', now(), now() + interval '10 minutes', false, false)`,
	} {
		if _, err := pool.Exec(ctx, q); err != nil {
			t.Fatal(err)
		}
	}
	dump := func(p *pgxpool.Pool, query string) string {
		rows, err := p.Query(ctx, query)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		var out []string
		for rows.Next() {
			var s string
			if err := rows.Scan(&s); err != nil {
				t.Fatal(err)
			}
			out = append(out, s)
		}
		return strings.Join(out, "\n")
	}
	const codes = `SELECT (to_jsonb(t) - 'mail_counted')::text FROM login_codes t ORDER BY id`
	const users = `SELECT t::text FROM users t ORDER BY 1`
	codesBefore, usersBefore := dump(pool, codes), dump(pool, users)
	if strings.Count(codesBefore, "\n") != 2 {
		t.Fatalf("baseline codes: %s", codesBefore)
	}
	pool.Close()

	p, err := Open(ctx, u)
	if err != nil {
		t.Fatalf("Open on a database at 0028: %v", err)
	}
	defer p.Close()
	if got := dump(p.pool, codes); got != codesBefore {
		t.Errorf("login codes changed by 0029:\nbefore %s\nafter  %s", codesBefore, got)
	}
	if got := dump(p.pool, users); got != usersBefore {
		t.Errorf("users changed by 0029:\nbefore %s\nafter  %s", usersBefore, got)
	}
	var counted, total int
	if err := p.pool.QueryRow(ctx, `SELECT count(*) FILTER (WHERE mail_counted), count(*) FROM login_codes`).Scan(&counted, &total); err != nil || counted != 3 || total != 3 {
		t.Errorf("existing codes counted = %d of %d, %v; want 3 of 3", counted, total, err)
	}
	// The counter starts from the existing codes, per UTC day (the three rows
	// may straddle midnight, so the expectation is computed from them).
	const perDay = `SELECT COALESCE(string_agg(day::text || '=' || sent, ',' ORDER BY day), '') FROM %s`
	var counter, fromCodes string
	if err := p.pool.QueryRow(ctx, fmt.Sprintf(perDay, "login_mail_days")).Scan(&counter); err != nil {
		t.Fatal(err)
	}
	if err := p.pool.QueryRow(ctx, fmt.Sprintf(perDay, `(SELECT (created_at AT TIME ZONE 'UTC')::date AS day, count(*) AS sent FROM login_codes WHERE mail_counted GROUP BY 1) d`)).Scan(&fromCodes); err != nil {
		t.Fatal(err)
	}
	if counter == "" || counter != fromCodes {
		t.Errorf("login_mail_days = %q; want the codes counted per UTC day, %q", counter, fromCodes)
	}
	if _, err := p.pool.Exec(ctx, `INSERT INTO login_codes (email, salt, code_hash, created_at, expires_at, active) VALUES ('prev@example.com', '\x07', '\x08', now(), now() + interval '10 minutes', false)`); err != nil {
		t.Errorf("the previous binary's insert: %v", err)
	}
	var n int
	if err := p.pool.QueryRow(ctx, `SELECT count(*) FROM login_mail_settings`).Scan(&n); err != nil || n != 0 {
		t.Errorf("settings rows = %d, %v; want an empty table", n, err)
	}
	if got, err := p.LoginMailDailyCap(ctx); err != nil || got != DefaultLoginMailDailyCap {
		t.Errorf("cap = %d, %v; want the default", got, err)
	}
}
