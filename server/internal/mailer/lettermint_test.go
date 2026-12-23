package mailer

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

const testToken = "lm_fake_token_for_tests"

func TestLettermintSendsTheDocumentedRequest(t *testing.T) {
	var gotReq *http.Request
	var gotBody map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotReq = r
		b, _ := io.ReadAll(r.Body)
		json.Unmarshal(b, &gotBody)
		w.WriteHeader(202)
		w.Write([]byte(`{"message_id":"m1","status":"pending"}`))
	}))
	defer srv.Close()

	l := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL+"/v1/"))
	err := l.Send(context.Background(), Message{To: "ana@example.com", Subject: "S", Text: "T", HTML: "<p>H</p>", IdempotencyKey: "login-code-7"})
	if err != nil {
		t.Fatal(err)
	}
	if gotReq.Method != "POST" || gotReq.URL.Path != "/v1/send" {
		t.Errorf("request = %s %s, want POST /v1/send", gotReq.Method, gotReq.URL.Path)
	}
	for k, want := range map[string]string{
		"X-Lettermint-Token": testToken,
		"Idempotency-Key":    "login-code-7",
		"Content-Type":       "application/json",
	} {
		if got := gotReq.Header.Get(k); got != want {
			t.Errorf("header %s = %q, want %q", k, got, want)
		}
	}
	if gotReq.Header.Get("Authorization") != "" {
		t.Error("Lettermint takes the token in x-lettermint-token, not Authorization")
	}
	to, _ := gotBody["to"].([]any)
	if gotBody["from"] != testFrom || len(to) != 1 || to[0] != "ana@example.com" ||
		gotBody["subject"] != "S" || gotBody["text"] != "T" || gotBody["html"] != "<p>H</p>" {
		t.Errorf("body = %v", gotBody)
	}
}

func TestLettermintOmitsEmptyPartsAndKey(t *testing.T) {
	var gotReq *http.Request
	var gotBody map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotReq = r
		b, _ := io.ReadAll(r.Body)
		json.Unmarshal(b, &gotBody)
		w.WriteHeader(202)
	}))
	defer srv.Close()
	if err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL)).Send(context.Background(), Message{To: "a@example.com", Subject: "S", Text: "T"}); err != nil {
		t.Fatal(err)
	}
	if _, ok := gotBody["html"]; ok { // the API refuses a part shorter than 3 characters
		t.Errorf("empty html must be omitted: %v", gotBody)
	}
	if _, present := gotReq.Header["Idempotency-Key"]; present {
		t.Error("no Idempotency-Key was given, none must be sent")
	}
}

func TestLettermintFailuresAreSanitized(t *testing.T) {
	for _, status := range []int{400, 401, 403, 409, 422, 429, 500, 503} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(status)
			w.Write([]byte(`{"message":"ana@example.com 123456 ` + testToken + `"}`))
		}))
		err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL)).Send(context.Background(), Message{To: "ana@example.com", Subject: "123456"})
		srv.Close()
		var me *Error
		if !errors.As(err, &me) || me.Kind != "status" || me.Status != status {
			t.Fatalf("status %d: err = %v, want status *Error", status, err)
		}
		for _, secret := range []string{testToken, "ana@example.com", "123456", "127.0.0.1"} {
			if strings.Contains(err.Error(), secret) {
				t.Errorf("status %d: error leaks %q: %v", status, secret, err)
			}
		}
	}
}

func TestLettermintNetworkFailureIsSanitized(t *testing.T) {
	srv := httptest.NewServer(http.NotFoundHandler())
	url := srv.URL
	srv.Close()
	err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(url)).Send(context.Background(), Message{To: "ana@example.com"})
	var me *Error
	if !errors.As(err, &me) || me.Status != 0 || me.Kind != "network" {
		t.Fatalf("err = %v, want network *Error", err)
	}
	if strings.Contains(err.Error(), "127.0.0.1") || strings.Contains(err.Error(), testToken) {
		t.Errorf("error leaks details: %v", err)
	}
}

func TestLettermintDoesNotFollowRedirects(t *testing.T) {
	var hits atomic.Int32
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { hits.Add(1) }))
	defer other.Close()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, other.URL, http.StatusTemporaryRedirect)
	}))
	defer srv.Close()
	err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL)).Send(context.Background(), Message{To: "a@example.com"})
	var me *Error
	if !errors.As(err, &me) || me.Kind != "redirect" {
		t.Fatalf("err = %v, want redirect *Error", err)
	}
	if hits.Load() != 0 {
		t.Error("the redirect target received the token")
	}
}

func TestLettermintHonoursTheContext(t *testing.T) {
	block := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { <-block }))
	defer srv.Close()
	defer close(block)
	ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	start := time.Now()
	if err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL)).Send(ctx, Message{To: "a@example.com"}); err == nil {
		t.Fatal("want an error")
	}
	if time.Since(start) > 2*time.Second {
		t.Error("Send ignored the context")
	}
}

// A huge response body is read only up to a limit; a 202 stays a success.
func TestLettermintLimitsTheResponseBody(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(202)
		w.Write([]byte(strings.Repeat("x", 5<<20)))
	}))
	defer srv.Close()
	if err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL)).Send(context.Background(), Message{To: "a@example.com"}); err != nil {
		t.Fatal(err)
	}
}

// Lettermint's error code (error.code, e.g. IDEMPOTENCY_CONFLICT) is kept for
// the logs only when it is a documented one; anything else, including a code
// that echoes the token or free text, becomes a name from the status alone.
func TestLettermintErrorNameIsKept(t *testing.T) {
	for _, tc := range []struct {
		status int
		body   string
		want   string
	}{
		{409, `{"message":"x","error":{"code":"IDEMPOTENCY_CONFLICT","message":"ana@example.com"}}`, "idempotency_conflict"},
		{422, `{"error":{"code":"INVALID_IDEMPOTENCY_KEY"}}`, "invalid_idempotency_key"},
		{422, `{"error":{"code":"VALIDATION_ERROR"}}`, "validation_error"},
		{429, `{"error":{"code":"RATE_LIMITED"}}`, "rate_limited"},
		{422, `{"error":{"code":"Not A Code ana@example.com"}}`, "http_422"},
		{422, `{"error":{"code":"` + testToken + `"}}`, "http_422"},
		{422, `{"error":{"code":"lm_fake_test_token_plain"}}`, "http_422"},
		{409, `{"error":{"code":"idempotency_conflict"}}`, "http_409"},
		{500, `not json`, "http_500"},
	} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(tc.status)
			w.Write([]byte(tc.body))
		}))
		err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL)).Send(context.Background(), Message{To: "ana@example.com", Subject: "x"})
		srv.Close()
		var me *Error
		if !errors.As(err, &me) || me.Name != tc.want || me.Status != tc.status {
			t.Errorf("body %s: err = %#v, want name %q", tc.body, err, tc.want)
		}
		if strings.Contains(me.Name, strings.ToLower(testToken)) {
			t.Errorf("name leaks the token: %q", me.Name)
		}
	}
}

// Lettermint documents 202 Accepted only: any other 2xx is a refusal.
func TestLettermintAcceptsOnly202(t *testing.T) {
	for _, status := range []int{200, 201, 204, 206} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(status) }))
		err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL)).Send(context.Background(), Message{To: "ana@example.com", Subject: "x"})
		srv.Close()
		var me *Error
		if !errors.As(err, &me) || me.Kind != "status" || me.Status != status || me.Name != "http_"+strconv.Itoa(status) {
			t.Errorf("status %d: err = %#v, want a status refusal", status, err)
		}
	}
	// 202 without the documented JSON body is still the rule.
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(202) }))
	defer srv.Close()
	if err := NewLettermint(testToken, testFrom, WithLettermintBaseURL(srv.URL)).Send(context.Background(), Message{To: "ana@example.com", Subject: "x"}); err != nil {
		t.Errorf("202 = %v, want success", err)
	}
}
