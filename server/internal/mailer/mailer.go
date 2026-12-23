// Package mailer sends transactional email (login codes, reports, alerts)
// through Resend or Lettermint.
package mailer

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"
)

// Message is one email. IdempotencyKey makes a retried send a no-op at the
// provider.
type Message struct {
	To, Subject, Text, HTML, IdempotencyKey string
}

// Mailer sends a message. Implementations must return only sanitized errors
// (*Error): never the address, the body, the API credential or the endpoint.
type Mailer interface {
	Send(ctx context.Context, m Message) error
}

// Error is a sanitized send failure: Kind is a fixed category (network,
// status, redirect, encode) and Status the HTTP status when there was one.
type Error struct {
	Kind   string
	Status int
	// Name is the provider's error code from the response body: Resend's
	// "validation_error"-style name when it is a plain lower-case code (empty
	// otherwise); for Lettermint only a documented code, lower-cased, else
	// "http_<status>". Free text from the body is never kept.
	Name string
}

func (e *Error) Error() string {
	if e.Status != 0 {
		return fmt.Sprintf("mailer: %s (HTTP %d)", e.Kind, e.Status)
	}
	return "mailer: " + e.Kind
}

const (
	defaultBaseURL = "https://api.resend.com"
	sendTimeout    = 10 * time.Second
)

// Resend sends mail through the Resend HTTP API (POST /emails).
type Resend struct {
	apiKey, from, baseURL string
	client                *http.Client
}

// ResendOption customizes NewResend.
type ResendOption func(*Resend)

// WithBaseURL points the client at another endpoint (tests).
func WithBaseURL(u string) ResendOption {
	return func(r *Resend) { r.baseURL = strings.TrimRight(u, "/") }
}

// NewResend returns a Resend mailer sending as from. The API key is never
// logged or returned in errors.
func NewResend(apiKey, from string, opts ...ResendOption) *Resend {
	r := &Resend{apiKey: apiKey, from: from, baseURL: defaultBaseURL}
	for _, o := range opts {
		o(r)
	}
	r.client = &http.Client{
		Timeout: sendTimeout,
		// A redirect could forward the credential to another host: never follow.
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	return r
}

type resendBody struct {
	From    string   `json:"from"`
	To      []string `json:"to"`
	Subject string   `json:"subject"`
	Text    string   `json:"text"`
	HTML    string   `json:"html"`
}

// Send implements Mailer.
func (r *Resend) Send(ctx context.Context, m Message) error {
	body, err := json.Marshal(resendBody{From: r.from, To: []string{m.To}, Subject: m.Subject, Text: m.Text, HTML: m.HTML})
	if err != nil {
		return &Error{Kind: "encode"}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.baseURL+"/emails", bytes.NewReader(body))
	if err != nil {
		return &Error{Kind: "network"}
	}
	req.Header.Set("Authorization", "Bearer "+r.apiKey)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "BlackholeCast-server")
	if m.IdempotencyKey != "" {
		req.Header.Set("Idempotency-Key", m.IdempotencyKey)
	}
	resp, err := r.client.Do(req)
	if err != nil {
		return &Error{Kind: "network"}
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<16))
	switch {
	case resp.StatusCode >= 300 && resp.StatusCode < 400:
		return &Error{Kind: "redirect", Status: resp.StatusCode}
	case resp.StatusCode < 200 || resp.StatusCode >= 300:
		return &Error{Kind: "status", Status: resp.StatusCode, Name: errorName(raw)}
	}
	return nil
}

var errorNamePattern = regexp.MustCompile(`^[a-z_]{1,64}$`)

// errorName returns the "name" field of a Resend error body when it is a
// plain lower-case code, else "".
func errorName(body []byte) string {
	var e struct {
		Name string `json:"name"`
	}
	if json.Unmarshal(body, &e) != nil || !errorNamePattern.MatchString(e.Name) {
		return ""
	}
	return e.Name
}
