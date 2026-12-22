package store

import (
	"context"
	"strings"
	"testing"
)

// app_build_limits has the shape migration 0026 documents.
func TestAppBuildLimitsTableShape(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	rows, err := p.pool.Query(ctx, `SELECT column_name, data_type, is_nullable FROM information_schema.columns
		WHERE table_schema = current_schema() AND table_name = 'app_build_limits' ORDER BY ordinal_position`)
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
	want := "platform/text/NO min_build/integer/NO highest_seen/integer/NO min_set_at/timestamp with time zone/YES"
	if strings.Join(got, " ") != want {
		t.Errorf("columns:\n got %s\nwant %s", strings.Join(got, " "), want)
	}
	var fks int
	if err := p.pool.QueryRow(ctx, `SELECT count(*) FROM pg_constraint WHERE conrelid = 'app_build_limits'::regclass AND contype = 'f'`).Scan(&fks); err != nil || fks != 0 {
		t.Errorf("foreign keys = %d, %v", fks, err)
	}
}

// The database refuses what the Go validation refuses, and a minimum above the
// highest seen build, even when written by hand.
func TestAppBuildLimitsTableConstraints(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	const ins = `INSERT INTO app_build_limits (platform, min_build, highest_seen) VALUES ($1, $2, $3)`
	if _, err := p.pool.Exec(ctx, ins, "ios", 20, 25); err != nil {
		t.Fatalf("valid row: %v", err)
	}
	for name, args := range map[string][]any{
		"duplicate platform":    {"ios", 0, 0},
		"unknown platform":      {"web", 0, 0},
		"upper-case platform":   {"IOS", 0, 0},
		"negative minimum":      {"android", -1, 5},
		"negative highest seen": {"android", 0, -1},
		"minimum above seen":    {"android", 6, 5},
	} {
		if _, err := p.pool.Exec(ctx, ins, args...); err == nil {
			t.Errorf("%s: row accepted", name)
		}
	}
	if _, err := p.pool.Exec(ctx, `UPDATE app_build_limits SET min_build = 26 WHERE platform = 'ios'`); err == nil {
		t.Error("an update that puts the minimum above the highest seen was accepted")
	}
}
