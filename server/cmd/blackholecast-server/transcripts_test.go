package main

import (
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

func TestTranscriptLimitsFromEnv(t *testing.T) {
	def := httpapi.DefaultTranscriptLimits()
	if def != (httpapi.TranscriptLimits{MaxBytes: 1 << 20, QuotaBytes: 100 << 20, QuotaCount: 1000}) {
		t.Fatalf("defaults = %+v, want 1 MiB per transcript, 100 MiB and 1000 per user", def)
	}
	get := func(env map[string]string) httpapi.TranscriptLimits {
		return transcriptLimits(func(k string) string { return env[k] })
	}
	if got := get(nil); got != def {
		t.Errorf("unset = %+v", got)
	}
	got := get(map[string]string{
		"BLACKHOLECAST_TRANSCRIPT_MAX_BYTES": "2048", "BLACKHOLECAST_TRANSCRIPT_QUOTA_BYTES": " 4096 ", "BLACKHOLECAST_TRANSCRIPT_QUOTA_COUNT": "7"})
	if got != (httpapi.TranscriptLimits{MaxBytes: 2048, QuotaBytes: 4096, QuotaCount: 7}) {
		t.Errorf("set = %+v", got)
	}
	// A value that is not a positive whole number keeps the default and warns, naming the variable and never the value.
	logs := captureLogs(t)
	for _, bad := range []string{"abc", "0", "-5", "1.5", "10MB", "99999999999999999999"} {
		got := get(map[string]string{"BLACKHOLECAST_TRANSCRIPT_QUOTA_COUNT": bad, "BLACKHOLECAST_TRANSCRIPT_MAX_BYTES": "512"})
		if got.QuotaCount != def.QuotaCount || got.MaxBytes != 512 {
			t.Errorf("%q: %+v", bad, got)
		}
	}
	if !strings.Contains(logs.String(), "BLACKHOLECAST_TRANSCRIPT_QUOTA_COUNT") || strings.Contains(logs.String(), "10MB") {
		t.Errorf("logs = %s", logs)
	}
}

// The limits from the environment reach the handler.
func TestTranscriptLimitsAreAppliedByTheHandler(t *testing.T) {
	fake := storetest.NewFake()
	const access = "access-token-for-the-test"
	h := sha256.Sum256([]byte(access))
	now := time.Now()
	if _, err := fake.ReserveLoginCode(context.Background(), store.NewLoginCode{Email: "a@example.com", Salt: []byte("s"), Hash: []byte("h"), Now: now, Expires: now.Add(time.Minute)}, store.RateLimit{Max: 5, Window: time.Hour}); err != nil {
		t.Fatal(err)
	}
	if err := fake.ActivateLoginCode(context.Background(), 1); err != nil {
		t.Fatal(err)
	}
	if _, err := fake.SignIn(context.Background(), store.SignInParams{Email: "a@example.com", Check: func(_, _ []byte) bool { return true }, MaxAttempts: 5,
		DeviceName: "d", Now: now, Tokens: store.Tokens{AccessHash: h[:], AccessExpires: now.Add(time.Hour), RefreshHash: []byte("r"), RefreshExpires: now.Add(time.Hour)}}); err != nil {
		t.Fatal(err)
	}
	env := map[string]string{"BLACKHOLECAST_TRANSCRIPT_QUOTA_COUNT": "1"}
	handler := newHandler(func(k string) string { return env[k] }, httpapi.WithStore(fake), httpapi.WithTranscripts(fake))
	put := func(id string) int {
		var gz bytes.Buffer
		w := gzip.NewWriter(&gz)
		w.Write([]byte("WEBVTT\n"))
		w.Close()
		sum := sha256.Sum256([]byte("WEBVTT\n"))
		req := httptest.NewRequest(http.MethodPut, "/v1/transcripts/"+id, &gz)
		req.Header.Set("Authorization", "Bearer "+access)
		req.Header.Set("X-Sha256", hex.EncodeToString(sum[:]))
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec.Code
	}
	if got := put(strings.Repeat("a", 64)); got != http.StatusCreated {
		t.Fatalf("first = %d", got)
	}
	if got := put(strings.Repeat("b", 64)); got != http.StatusRequestEntityTooLarge {
		t.Errorf("second = %d, want 413 (QUOTA_COUNT=1)", got)
	}
}

type orphanPurgerSpy struct {
	mu      sync.Mutex
	cutoffs []time.Time
	err     error
}

func (p *orphanPurgerSpy) PurgeOrphanBlobs(_ context.Context, before time.Time) (int64, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.cutoffs = append(p.cutoffs, before)
	return 0, p.err
}

func (p *orphanPurgerSpy) calls() []time.Time {
	p.mu.Lock()
	defer p.mu.Unlock()
	return append([]time.Time(nil), p.cutoffs...)
}

func TestOrphanBlobPurgeLoopRunsOnScheduleAndStopsOnShutdown(t *testing.T) {
	logs := captureLogs(t)
	p := &orphanPurgerSpy{err: errors.New("db failure for secret.person@example.com")}
	base := time.Date(2026, 11, 20, 12, 0, 0, 0, time.UTC)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		purgeOrphanBlobs(ctx, p, 5*time.Millisecond, func() time.Time { return base })
		close(done)
	}()
	deadline := time.After(5 * time.Second)
	for len(p.calls()) < 3 { // keeps going after an error
		select {
		case <-deadline:
			t.Fatalf("only %d purges", len(p.calls()))
		case <-time.After(time.Millisecond):
		}
	}
	cancel()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the purge loop did not stop on shutdown")
	}
	for _, c := range p.calls() {
		if want := base.Add(-store.OrphanBlobGrace); !c.Equal(want) {
			t.Fatalf("cutoff = %s, want %s", c, want)
		}
	}
	if strings.Contains(logs.String(), "secret.person") || !strings.Contains(logs.String(), "orphan transcript blob purge failed") {
		t.Errorf("logs = %q", logs)
	}
	if store.OrphanBlobGrace != 24*time.Hour {
		t.Errorf("grace = %s, want 24h", store.OrphanBlobGrace)
	}
}

// Retention does not depend on the server staying up an hour: the purge also runs at start-up, before the first tick.
func TestOrphanBlobPurgeRunsAtStartUp(t *testing.T) {
	p := &orphanPurgerSpy{}
	base := time.Date(2026, 11, 20, 12, 0, 0, 0, time.UTC)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		purgeOrphanBlobs(ctx, p, time.Hour, func() time.Time { return base })
		close(done)
	}()
	deadline := time.After(5 * time.Second)
	for len(p.calls()) < 1 {
		select {
		case <-deadline:
			t.Fatal("no purge at start-up (the interval is one hour)")
		case <-time.After(time.Millisecond):
		}
	}
	cancel()
	<-done
	if c := p.calls(); len(c) != 1 || !c[0].Equal(base.Add(-store.OrphanBlobGrace)) {
		t.Errorf("start-up purge cutoffs = %v", c)
	}
}
