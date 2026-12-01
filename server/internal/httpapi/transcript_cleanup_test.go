package httpapi_test

import (
	"context"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
)

// blockingCleanup is a blob store whose cleanup never returns until its context ends.
type blockingCleanup struct {
	store.BlobStore
	mu    sync.Mutex
	calls [][]string
}

func (b *blockingCleanup) DeleteIfStale(ctx context.Context, _ string, ids []string, _ time.Time) error {
	b.mu.Lock()
	b.calls = append(b.calls, ids)
	b.mu.Unlock()
	<-ctx.Done()
	return ctx.Err()
}

func TestTranscriptCleanupIsBoundedBatchedAndLoggedOnce(t *testing.T) {
	blocked := &blockingCleanup{}
	e := newEnv(t, httpapi.WithTranscripts(blocked), httpapi.WithBlobCleanupTimeout(50*time.Millisecond))
	blocked.BlobStore = e.st
	tok := e.signIn("a@example.com", "mac").AccessToken
	id2 := transcriptID(feed, "ep2")
	start := time.Now()
	done := make(chan struct{})
	go func() {
		defer close(done)
		e.syncOK(tok, req(nil, changes("generated_transcript",
			transcriptMeta(tid, feed, "ep1", 1, sha([]byte("1")), true, nowMS, "mac"),
			transcriptMeta(id2, feed, "ep2", 1, sha([]byte("2")), true, nowMS, "mac"))))
	}()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the sync response waited for a blocked cleanup")
	}
	if d := time.Since(start); d > 2*time.Second {
		t.Errorf("sync took %s with a 50ms cleanup budget", d)
	}
	blocked.mu.Lock()
	calls := blocked.calls
	blocked.mu.Unlock()
	if len(calls) != 1 || len(calls[0]) != 2 {
		t.Fatalf("cleanup calls = %v, want one call with both ids", calls)
	}
	logs := e.logs.String()
	if n := strings.Count(logs, "delete stale transcript"); n != 1 {
		t.Errorf("failure logged %d times, want once: %s", n, logs)
	}
	if strings.Contains(logs, tid) || strings.Contains(logs, id2) {
		t.Errorf("logs carry a full id: %s", logs)
	}
}
