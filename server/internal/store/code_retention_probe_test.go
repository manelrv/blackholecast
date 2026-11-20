package store

import (
	"context"
	"testing"
	"time"
)

func TestStartupPurgesDayOldLoginCodes(t *testing.T) {
	ctx := context.Background()
	url := newSchema(t)
	p, err := Open(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	created := time.Now().Add(-25 * time.Hour)
	_, err = p.ReserveLoginCode(ctx, NewLoginCode{
		Email: "retention@example.com", Salt: make([]byte, 16), Hash: make([]byte, 32),
		Now: created, Expires: created.Add(10 * time.Minute),
	}, RateLimit{Max: 5, Window: time.Hour})
	p.Close()
	if err != nil {
		t.Fatal(err)
	}
	p, err = Open(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	var n int
	if err := p.pool.QueryRow(ctx, "SELECT count(*) FROM login_codes").Scan(&n); err != nil {
		t.Fatal(err)
	}
	if n != 0 {
		t.Errorf("day-old login rows left after startup: %d", n)
	}
}
