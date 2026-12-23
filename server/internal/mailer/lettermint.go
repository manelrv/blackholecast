package mailer

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strconv"
	"strings"
)

// Lettermint's sending API, confirmed against its docs on 2026-12-23:
// https://lettermint.co/docs/api-reference/sending/send and
// https://lettermint.co/docs/platform/emails/idempotency.
const defaultLettermintBaseURL = "https://api.lettermint.co/v1"

// Lettermint sends mail through the Lettermint HTTP API (POST /v1/send). The
// only success is 202 Accepted, the one status the docs give for it (a 204 or
// any other 2xx is not documented, so it is a refusal); a redirect, any other
// status or a network failure is a sanitized *Error, so callers treat it as a
// refusal. Nothing the provider sends is copied into the Error.
type Lettermint struct {
	token, from, baseURL string
	client               *http.Client
}

// LettermintOption customizes NewLettermint.
type LettermintOption func(*Lettermint)

// WithLettermintBaseURL points the client at another endpoint (tests).
func WithLettermintBaseURL(u string) LettermintOption {
	return func(l *Lettermint) { l.baseURL = strings.TrimRight(u, "/") }
}

// NewLettermint returns a Lettermint mailer sending as from. The project
// token is never logged or returned in errors.
func NewLettermint(token, from string, opts ...LettermintOption) *Lettermint {
	l := &Lettermint{token: token, from: from, baseURL: defaultLettermintBaseURL}
	for _, o := range opts {
		o(l)
	}
	l.client = &http.Client{
		Timeout: sendTimeout,
		// A redirect could forward the token to another host: never follow.
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	return l
}

// lettermintBody: html and text are omitted when empty because the API
// refuses a part shorter than 3 characters.
type lettermintBody struct {
	From    string   `json:"from"`
	To      []string `json:"to"`
	Subject string   `json:"subject"`
	Text    string   `json:"text,omitempty"`
	HTML    string   `json:"html,omitempty"`
}

// Send implements Mailer.
func (l *Lettermint) Send(ctx context.Context, m Message) error {
	body, err := json.Marshal(lettermintBody{From: l.from, To: []string{m.To}, Subject: m.Subject, Text: m.Text, HTML: m.HTML})
	if err != nil {
		return &Error{Kind: "encode"}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, l.baseURL+"/send", bytes.NewReader(body))
	if err != nil {
		return &Error{Kind: "network"}
	}
	req.Header.Set("x-lettermint-token", l.token)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "BlackholeCast-server")
	if m.IdempotencyKey != "" {
		req.Header.Set("Idempotency-Key", m.IdempotencyKey)
	}
	resp, err := l.client.Do(req)
	if err != nil {
		return &Error{Kind: "network"}
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<16))
	switch {
	case resp.StatusCode >= 300 && resp.StatusCode < 400:
		return &Error{Kind: "redirect", Status: resp.StatusCode}
	case resp.StatusCode != http.StatusAccepted:
		return &Error{Kind: "status", Status: resp.StatusCode, Name: lettermintErrorName(resp.StatusCode, raw)}
	}
	return nil
}

// lettermintCodes are the error.code values documented on
// https://lettermint.co/docs/api-reference/sending/send (403, 409, 422, 429
// and 500 responses) and https://lettermint.co/docs/platform/emails/idempotency.
// Only these are ever kept, so a body can never smuggle text (a token, an
// address) into the Error or the logs.
var lettermintCodes = map[string]bool{
	"FEATURE_NOT_AVAILABLE":   true,
	"IDEMPOTENCY_CONFLICT":    true,
	"INVALID_IDEMPOTENCY_KEY": true,
	"INVALID_SCHEDULE":        true,
	"VALIDATION_ERROR":        true,
	"RATE_LIMITED":            true,
	"INTERNAL_ERROR":          true,
}

// lettermintErrorName returns error.code of a Lettermint error body, lower-
// cased, when it is exactly a documented code; otherwise a name made from the
// HTTP status alone (e.g. "http_422").
func lettermintErrorName(status int, body []byte) string {
	var e struct {
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	if json.Unmarshal(body, &e) == nil && lettermintCodes[e.Error.Code] {
		return strings.ToLower(e.Error.Code)
	}
	return "http_" + strconv.Itoa(status)
}
