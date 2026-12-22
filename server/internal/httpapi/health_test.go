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
