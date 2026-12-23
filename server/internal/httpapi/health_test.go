package httpapi_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store/storetest"
)

func TestHealthReturnsOK(t *testing.T) {
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/health", nil)

	httpapi.NewHandler().ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want %d", rec.Code, http.StatusOK)
	}
	if got := rec.Header().Get("Content-Type"); got != "application/json" {
		t.Fatalf("Content-Type = %q, want %q", got, "application/json")
	}
	var body map[string]string
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("body is not JSON: %v (%q)", err, rec.Body.String())
	}
	if len(body) != 1 || body["status"] != "ok" {
		t.Fatalf("body = %v, want {\"status\":\"ok\"}", body)
	}
}

// The running commit is how the deploy workflow tells production's version
// (T6b of odd/tasks/launch-fixes.md): only a field is added.
func TestHealthNamesTheRunningCommit(t *testing.T) {
	const commit = "0123456789abcdef0123456789abcdef01234567"
	st := &pingStore{Fake: storetest.NewFake()}
	h := httpapi.NewHandler(httpapi.WithStore(st), httpapi.WithCommit(commit))

	rec := do(h, "/health", "")
	want := "{\"status\":\"ok\",\"commit\":\"" + commit + "\"}\n"
	if rec.Code != 200 || rec.Body.String() != want {
		t.Fatalf("%d %q, want 200 %q", rec.Code, rec.Body.String(), want)
	}
	if st.calls != 1 {
		t.Fatalf("%d pings, want 1 (the ping still runs)", st.calls)
	}

	// Without a database the route is liveness only and names the commit too.
	rec = do(httpapi.NewHandler(httpapi.WithCommit(commit)), "/health", "")
	if rec.Code != 200 || rec.Body.String() != "{\"status\":\"ok\",\"commit\":\""+commit+"\"}\n" {
		t.Fatalf("no database: %d %q", rec.Code, rec.Body.String())
	}
}

// The 503 answer is the error envelope (it has no status field): it is
// unchanged and does not name the commit.
func TestHealthDownKeepsItsAnswerWithAVersion(t *testing.T) {
	st := &pingStore{Fake: storetest.NewFake(), err: errors.New("down")}
	h := httpapi.NewHandler(httpapi.WithStore(st), httpapi.WithCommit("0123456789abcdef0123456789abcdef01234567"))

	rec := do(h, "/health", "")
	want := "{\"error\":{\"code\":\"database_unavailable\",\"message\":\"the database is not answering\"}}\n"
	if rec.Code != 503 || rec.Body.String() != want {
		t.Fatalf("%d %q, want 503 %q", rec.Code, rec.Body.String(), want)
	}
}

func TestHealthRejectsOtherMethods(t *testing.T) {
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/health", nil)

	httpapi.NewHandler().ServeHTTP(rec, req)

	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("status = %d, want %d", rec.Code, http.StatusMethodNotAllowed)
	}
}

func TestUnknownPathReturnsNotFound(t *testing.T) {
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/nope", nil)

	httpapi.NewHandler().ServeHTTP(rec, req)

	if rec.Code != http.StatusNotFound {
		t.Fatalf("status = %d, want %d", rec.Code, http.StatusNotFound)
	}
}

// pingStore is the fake store with a database ping that can fail and counts
// its calls.
type pingStore struct {
	*storetest.Fake
	err   error
	calls int
}

func (p *pingStore) Ping(context.Context) error {
	p.calls++
	return p.err
}

func TestHealthChecksTheDatabase(t *testing.T) {
	st := &pingStore{Fake: storetest.NewFake()}
	h := httpapi.NewHandler(httpapi.WithStore(st))

	rec := do(h, "/health", "")
	if rec.Code != 200 || rec.Body.String() != "{\"status\":\"ok\"}\n" {
		t.Fatalf("database up: %d %q, want 200 {\"status\":\"ok\"}", rec.Code, rec.Body.String())
	}
	if st.calls != 1 {
		t.Fatalf("database up: %d pings, want 1", st.calls)
	}
}

func TestHealthFailsWhenTheDatabaseIsDown(t *testing.T) {
	st := &pingStore{Fake: storetest.NewFake(), err: errors.New("connection refused")}
	h := httpapi.NewHandler(httpapi.WithStore(st))

	rec := do(h, "/health", "")
	if rec.Code != 503 {
		t.Fatalf("database down: status %d, want 503", rec.Code)
	}
	var body struct {
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("database down: body %q is not the error envelope: %v", rec.Body.String(), err)
	}
	if body.Error.Code != "database_unavailable" {
		t.Errorf("database down: code %q, want database_unavailable", body.Error.Code)
	}
	if got := rec.Body.String(); strings.Contains(got, "connection refused") {
		t.Errorf("database down: body leaks the driver error: %q", got)
	}
}

// /health is open to anyone, so a flood of it must not become a flood of
// database pings: the answer is reused for 5 seconds.
func TestHealthReusesTheDatabaseAnswerBriefly(t *testing.T) {
	now := time.Date(2026, 12, 22, 9, 0, 0, 0, time.UTC)
	st := &pingStore{Fake: storetest.NewFake()}
	h := httpapi.NewHandler(httpapi.WithStore(st), httpapi.WithClock(func() time.Time { return now }))

	for range 5 {
		if rec := do(h, "/health", ""); rec.Code != 200 {
			t.Fatalf("status %d, want 200", rec.Code)
		}
	}
	if st.calls != 1 {
		t.Fatalf("5 requests within the TTL: %d pings, want 1", st.calls)
	}

	st.err = errors.New("down")
	now = now.Add(5*time.Second - time.Millisecond)
	if rec := do(h, "/health", ""); rec.Code != 200 {
		t.Fatalf("just before the TTL: status %d, want the reused 200", rec.Code)
	}
	now = now.Add(time.Millisecond)
	if rec := do(h, "/health", ""); rec.Code != 503 {
		t.Fatalf("at the TTL: status %d, want 503 from a new ping", rec.Code)
	}
	if st.calls != 2 {
		t.Fatalf("after the TTL: %d pings, want 2", st.calls)
	}
}

// blockingPingStore's first ping waits for release, then reports whether its
// context was cancelled.
type blockingPingStore struct {
	*storetest.Fake
	entered, release chan struct{}
	calls            int
}

func (b *blockingPingStore) Ping(ctx context.Context) error {
	b.calls++
	if b.calls == 1 {
		close(b.entered)
		<-b.release
	}
	return ctx.Err()
}

// A client that hangs up during the ping must not leave a "down" answer for
// everyone else.
func TestHealthClientHangupDoesNotCacheDown(t *testing.T) {
	st := &blockingPingStore{Fake: storetest.NewFake(), entered: make(chan struct{}), release: make(chan struct{})}
	h := httpapi.NewHandler(httpapi.WithStore(st))

	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan int, 1)
	go func() {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequestWithContext(ctx, http.MethodGet, "/health", nil))
		done <- rec.Code
	}()
	<-st.entered
	cancel()
	close(st.release)
	if code := <-done; code != 200 {
		t.Fatalf("hung-up request: status %d, want 200 (the ping ignores the client's cancel)", code)
	}
	if rec := do(h, "/health", ""); rec.Code != 200 || st.calls != 1 {
		t.Fatalf("next request: status %d with %d pings, want the reused 200 and 1 ping", rec.Code, st.calls)
	}
}
