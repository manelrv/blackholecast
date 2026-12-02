// Package podcastindex is a minimal client for the Podcast Index API
// (https://podcastindex-org.github.io/docs-api/), limited to search/byterm, search/byperson, podcasts/byfeedurl, podcasts/byguid, podcasts/trending, categories/list and add/byfeedurl.
//
// Errors returned by this package never contain the API secret, the
// authorization headers or the search text.
package podcastindex

import (
	"context"
	"crypto/sha1" //nolint:gosec // SHA-1 is mandated by the Podcast Index auth scheme.
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const (
	// DefaultBaseURL is the production API root.
	DefaultBaseURL = "https://api.podcastindex.org/api/1.0"
	// DefaultTimeout bounds a whole upstream request.
	DefaultTimeout = 10 * time.Second

	maxResponseBytes = 8 << 20
)

// ErrUpstream wraps every failure talking to Podcast Index (network, timeout,
// non-200 status, undecodable body).
var ErrUpstream = errors.New("podcastindex: upstream failure")

// Sanitized failure categories. Their text is fixed: it never contains the
// query, credentials, URLs or any transport error text.
var (
	errTimeout  = fmt.Errorf("%w: timeout", ErrUpstream)
	errNetwork  = fmt.Errorf("%w: network error", ErrUpstream)
	errRedirect = fmt.Errorf("%w: redirect", ErrUpstream)
	errDecode   = fmt.Errorf("%w: decode error", ErrUpstream)
)

// statusError is a non-200 answer; its text carries only the status code.
type statusError struct{ code int }

func (e *statusError) Error() string {
	return fmt.Sprintf("%s: status %d", ErrUpstream.Error(), e.code)
}
func (e *statusError) Unwrap() error { return ErrUpstream }

// FailureCategory names a failure for logs: timeout, network, redirect,
// "status N", decode, or other. It never includes URLs, queries, credentials
// or transport error text. nil is "none".
func FailureCategory(err error) string {
	var se *statusError
	switch {
	case err == nil:
		return "none"
	case errors.Is(err, errTimeout), errors.Is(err, context.DeadlineExceeded):
		return "timeout"
	case errors.Is(err, errNetwork):
		return "network"
	case errors.Is(err, errRedirect):
		return "redirect"
	case errors.Is(err, errDecode):
		return "decode"
	case errors.As(err, &se):
		return fmt.Sprintf("status %d", se.code)
	}
	return "other"
}

func isTimeout(err error) bool {
	var ne net.Error
	return errors.Is(err, context.DeadlineExceeded) || (errors.As(err, &ne) && ne.Timeout())
}

// Podcast is one search result. Optional fields are nil when upstream has no
// (or an empty) value.
type Podcast struct {
	FeedURL      string
	Title        string
	Author       *string
	ImageURL     *string
	Description  *string
	EpisodeCount *int
	Language     *string
}

// Client calls Podcast Index with the documented auth headers.
type Client struct {
	apiKey    string
	apiSecret string
	baseURL   string
	userAgent string
	http      *http.Client
	now       func() time.Time
}

// Option customizes a Client.
type Option func(*Client)

// WithBaseURL overrides the API root (tests).
func WithBaseURL(u string) Option { return func(c *Client) { c.baseURL = strings.TrimRight(u, "/") } }

// WithClock injects the time source used for X-Auth-Date (tests).
func WithClock(now func() time.Time) Option { return func(c *Client) { c.now = now } }

// WithUserAgent sets the User-Agent header.
func WithUserAgent(ua string) Option { return func(c *Client) { c.userAgent = ua } }

// WithTimeout sets the per-request timeout (default DefaultTimeout).
func WithTimeout(d time.Duration) Option { return func(c *Client) { c.http.Timeout = d } }

// New builds a client for the given credentials.
func New(apiKey, apiSecret string, opts ...Option) *Client {
	c := &Client{
		apiKey:    apiKey,
		apiSecret: apiSecret,
		baseURL:   DefaultBaseURL,
		userAgent: "BlackholeCast-server/dev",
		http: &http.Client{
			Timeout:       DefaultTimeout,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
		now: time.Now,
	}
	for _, o := range opts {
		o(c)
	}
	return c
}

type feed struct {
	URL          string `json:"url"`
	Title        string `json:"title"`
	Author       string `json:"author"`
	Image        string `json:"image"`
	Artwork      string `json:"artwork"`
	Description  string `json:"description"`
	EpisodeCount *int   `json:"episodeCount"`
	Language     string `json:"language"`
}

// SearchByTerm calls GET /search/byterm?q=<q>&max=<limit>, drops entries
// without an http(s) feed URL and de-duplicates by feed URL (first wins).
func (c *Client) SearchByTerm(ctx context.Context, q string, limit int) ([]Podcast, error) {
	params := url.Values{}
	params.Set("q", q)
	params.Set("max", strconv.Itoa(limit))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+"/search/byterm?"+params.Encode(), nil)
	if err != nil {
		return nil, fmt.Errorf("%w: build request", ErrUpstream)
	}
	c.sign(req)

	resp, err := c.send(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	// Envelope: {"status":"true","feeds":[...]}. Anything else (status not
	// true, feeds missing, null or not a list) is a failure, never an empty result.
	var env struct {
		Status json.RawMessage `json:"status"`
		Feeds  json.RawMessage `json:"feeds"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxResponseBytes)).Decode(&env); err != nil {
		return nil, errDecode
	}
	if !statusIsTrue(env.Status) {
		return nil, errDecode
	}
	var body struct{ Feeds []feed }
	if len(env.Feeds) == 0 || env.Feeds[0] != '[' || json.Unmarshal(env.Feeds, &body.Feeds) != nil {
		return nil, errDecode
	}

	out := make([]Podcast, 0, len(body.Feeds))
	seen := make(map[string]struct{}, len(body.Feeds))
	for _, f := range body.Feeds {
		if !isHTTPURL(f.URL) {
			continue
		}
		if _, dup := seen[f.URL]; dup {
			continue
		}
		seen[f.URL] = struct{}{}
		image := f.Image
		if image == "" {
			image = f.Artwork
		}
		out = append(out, Podcast{
			FeedURL:      f.URL,
			Title:        f.Title,
			Author:       nonEmpty(f.Author),
			ImageURL:     nonEmpty(image),
			Description:  nonEmpty(f.Description),
			EpisodeCount: f.EpisodeCount,
			Language:     nonEmpty(f.Language),
		})
	}
	return out, nil
}

// sign sets the documented headers. X-Auth-Date is the UTC unix time in whole
// seconds and Authorization is lowercase hex sha1(key + secret + date).
func (c *Client) sign(req *http.Request) {
	date := strconv.FormatInt(c.now().Unix(), 10)
	sum := sha1.Sum([]byte(c.apiKey + c.apiSecret + date)) //nolint:gosec
	req.Header.Set("User-Agent", c.userAgent)
	req.Header.Set("X-Auth-Key", c.apiKey)
	req.Header.Set("X-Auth-Date", date)
	req.Header.Set("Authorization", hex.EncodeToString(sum[:]))
	req.Header.Set("Accept", "application/json")
}

// send performs req and maps failures to fixed sanitized errors. A nil error
// means a 200 response whose body the caller must close.
func (c *Client) send(req *http.Request) (*http.Response, error) {
	resp, err := c.http.Do(req)
	if err != nil {
		// Transport errors embed URLs (query, redirect targets) and addresses:
		// never keep their text, only a fixed category.
		if isTimeout(err) {
			return nil, errTimeout
		}
		return nil, errNetwork
	}
	switch {
	case resp.StatusCode >= 300 && resp.StatusCode < 400:
		// Redirects are not followed: they could forward the credentials.
		resp.Body.Close()
		return nil, errRedirect
	case resp.StatusCode != http.StatusOK:
		resp.Body.Close()
		return nil, &statusError{code: resp.StatusCode}
	}
	return resp, nil
}

// statusIsTrue accepts the documented string "true" and a JSON true.
func statusIsTrue(raw json.RawMessage) bool {
	switch string(raw) {
	case `"true"`, `true`:
		return true
	}
	return false
}

func isHTTPURL(s string) bool {
	u, err := url.Parse(s)
	if err != nil || u.Host == "" {
		return false
	}
	return u.Scheme == "http" || u.Scheme == "https"
}

func nonEmpty(s string) *string {
	if s == "" {
		return nil
	}
	return &s
}
