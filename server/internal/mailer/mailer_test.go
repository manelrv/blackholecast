package mailer

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

const (
	testKey  = "re_fake_key_for_tests"
	testFrom = "BlackholeCast <login@blackholecast.com>"
)

func TestLoginCodeTexts(t *testing.T) {
	cases := map[string]struct{ subject, intro, expiry string }{
		"en": {"Your BlackholeCast code: 123456", "Your BlackholeCast code is 123456.", "It expires in 10 minutes."},
		"es": {"Tu código de BlackholeCast: 123456", "Tu código de BlackholeCast es 123456.", "Caduca en 10 minutos."},
		"ca": {"El teu codi de BlackholeCast: 123456", "El teu codi de BlackholeCast és 123456.", "Caduca d'aquí a 10 minuts."},
	}
	for locale, want := range cases {
		t.Run(locale, func(t *testing.T) {
			subject, text, html := LoginCode(locale, "123456")
			if subject != want.subject {
				t.Errorf("subject = %q, want %q", subject, want.subject)
			}
			for _, part := range []string{want.intro, want.expiry} {
				if !strings.Contains(text, part) {
					t.Errorf("text %q lacks %q", text, part)
				}
			}
			if !strings.Contains(html, "123456") || !strings.Contains(html, "<html") {
				t.Errorf("html = %q", html)
			}
		})
	}
}

func TestLoginCodeLocaleFallbackAndRegionTags(t *testing.T) {
	enSubject, _, _ := LoginCode("en", "000000")
	for _, l := range []string{"", "fr", "xx", "EN", "klingon"} {
		if s, _, _ := LoginCode(l, "000000"); s != enSubject {
			t.Errorf("locale %q: subject %q, want the English one", l, s)
		}
	}
	esSubject, _, _ := LoginCode("es", "000000")
	for _, l := range []string{"es-ES", "es_MX", "ES"} {
		if s, _, _ := LoginCode(l, "000000"); s != esSubject {
			t.Errorf("locale %q: subject %q, want the Spanish one", l, s)
		}
	}
}

func TestResendSendsTheDocumentedRequest(t *testing.T) {
	var gotReq *http.Request
	var gotBody map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotReq = r
		b, _ := io.ReadAll(r.Body)
		json.Unmarshal(b, &gotBody)
		w.WriteHeader(200)
		w.Write([]byte(`{"id":"x"}`))
	}))
	defer srv.Close()

	r := NewResend(testKey, testFrom, WithBaseURL(srv.URL))
	err := r.Send(context.Background(), Message{To: "ana@example.com", Subject: "S", Text: "T", HTML: "<p>H</p>", IdempotencyKey: "login-code-7"})
	if err != nil {
		t.Fatal(err)
	}
	if gotReq.Method != "POST" || gotReq.URL.Path != "/emails" {
		t.Errorf("request = %s %s, want POST /emails", gotReq.Method, gotReq.URL.Path)
	}
	for k, want := range map[string]string{
		"Authorization":   "Bearer " + testKey,
		"Idempotency-Key": "login-code-7",
		"Content-Type":    "application/json",
	} {
		if got := gotReq.Header.Get(k); got != want {
			t.Errorf("header %s = %q, want %q", k, got, want)
		}
	}
	if gotReq.Header.Get("User-Agent") == "" {
		t.Error("User-Agent is required by Resend")
	}
	to, _ := gotBody["to"].([]any)
	if gotBody["from"] != testFrom || len(to) != 1 || to[0] != "ana@example.com" ||
		gotBody["subject"] != "S" || gotBody["text"] != "T" || gotBody["html"] != "<p>H</p>" {
		t.Errorf("body = %v", gotBody)
	}
}

func TestResendFailuresAreSanitized(t *testing.T) {
	for _, status := range []int{400, 401, 422, 429, 500, 503} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(status)
			w.Write([]byte(`{"message":"ana@example.com 123456 ` + testKey + `"}`))
		}))
		err := NewResend(testKey, testFrom, WithBaseURL(srv.URL)).Send(context.Background(), Message{To: "ana@example.com", Subject: "123456"})
		srv.Close()
		var me *Error
		if !errors.As(err, &me) || me.Status != status {
			t.Fatalf("status %d: err = %v, want *Error with that status", status, err)
		}
		for _, secret := range []string{testKey, "ana@example.com", "123456", "127.0.0.1"} {
			if strings.Contains(err.Error(), secret) {
				t.Errorf("status %d: error leaks %q: %v", status, secret, err)
			}
		}
	}
}

func TestResendNetworkFailureIsSanitized(t *testing.T) {
	srv := httptest.NewServer(http.NotFoundHandler())
	url := srv.URL
	srv.Close() // nothing listens any more
	err := NewResend(testKey, testFrom, WithBaseURL(url)).Send(context.Background(), Message{To: "ana@example.com"})
	var me *Error
	if !errors.As(err, &me) || me.Status != 0 || me.Kind != "network" {
		t.Fatalf("err = %v, want network *Error", err)
	}
	if strings.Contains(err.Error(), "127.0.0.1") || strings.Contains(err.Error(), testKey) {
		t.Errorf("error leaks details: %v", err)
	}
}

func TestResendDoesNotFollowRedirects(t *testing.T) {
	var hits atomic.Int32
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { hits.Add(1) }))
	defer other.Close()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, other.URL, http.StatusTemporaryRedirect)
	}))
	defer srv.Close()
	err := NewResend(testKey, testFrom, WithBaseURL(srv.URL)).Send(context.Background(), Message{To: "a@example.com"})
	if err == nil {
		t.Fatal("a redirect must be a failure")
	}
	if hits.Load() != 0 {
		t.Error("the redirect target received the API key")
	}
}

func TestResendHonoursTheContext(t *testing.T) {
	block := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { <-block }))
	defer srv.Close()
	defer close(block)
	ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	start := time.Now()
	if err := NewResend(testKey, testFrom, WithBaseURL(srv.URL)).Send(ctx, Message{To: "a@example.com"}); err == nil {
		t.Fatal("want an error")
	}
	if time.Since(start) > 2*time.Second {
		t.Error("Send ignored the context")
	}
}

// Resend's error name (a fixed lower-case code) is kept for the logs; free
// text from the body never is.
func TestResendErrorNameIsKept(t *testing.T) {
	for body, want := range map[string]string{
		`{"statusCode":400,"name":"validation_error","message":"API key is invalid"}`: "validation_error",
		`{"name":"Not A Code ana@example.com"}`:                                       "",
		`not json`:                                                                    "",
	} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(400)
			w.Write([]byte(body))
		}))
		err := NewResend(testKey, testFrom, WithBaseURL(srv.URL)).Send(context.Background(), Message{To: "ana@example.com", Subject: "x"})
		srv.Close()
		var me *Error
		if !errors.As(err, &me) || me.Name != want {
			t.Errorf("body %s: err = %#v, want name %q", body, err, want)
		}
	}
}
