// Package radiobrowser is a minimal read-only client for the radio-browser.info
// API (https://api.radio-browser.info/): station search, popular stations of a
// country and one station by id.
//
// radio-browser runs several servers. The client finds them (DNS lookup of
// all.api.radio-browser.info, as the project documents) and tries another one
// when a server fails or times out. It never calls the click or vote
// endpoints: no listening data leaves the app (S4.5 of odd/tasks/live-radio.md).
//
// Errors returned by this package never contain the query or the server
// names: only a fixed category.
package radiobrowser

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/rand/v2"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	// DiscoveryHost is the round-robin name of every radio-browser server.
	DiscoveryHost = "all.api.radio-browser.info"
	// DefaultTimeout bounds one request to one server.
	DefaultTimeout = 4 * time.Second

	maxAttempts      = 3
	maxResponseBytes = 4 << 20
	serverListTTL    = time.Hour
	hostSuffix       = ".radio-browser.info"
)

// ErrUpstream wraps every failure talking to radio-browser (network, timeout,
// non-200 status, undecodable body) after the servers were tried.
var ErrUpstream = errors.New("radiobrowser: upstream failure")

// Error is an upstream failure with a fixed category: timeout, network,
// "status N" or decode.
type Error struct{ category string }

func (e *Error) Error() string    { return ErrUpstream.Error() + ": " + e.category }
func (e *Error) Unwrap() error    { return ErrUpstream }
func (e *Error) Category() string { return e.category }

// Station is a radio-browser station that passed the filters: its last check
// succeeded and its stream URL is http or https. Optional fields are nil when
// upstream has no (or an unusable) value.
type Station struct {
	ID          string // stationuuid
	Name        string
	StreamURL   string
	Homepage    *string
	Favicon     *string // https only
	CountryCode *string
	Languages   []string // language codes when radio-browser has them, else names, lower case
	Tags        []string
	Codec       *string
	Bitrate     *int
	HLS         bool
}

// SearchParams are the filters of Search. Name is required; the others may be
// empty. Language is a radio-browser language name (see LanguageName).
type SearchParams struct {
	Name, CountryCode, Language, Tag string
	Limit                            int
}

// Client calls radio-browser.
type Client struct {
	userAgent string
	http      *http.Client
	now       func() time.Time
	static    []string // base URLs that replace server discovery (tests, override)
	resolve   func(ctx context.Context) ([]string, error)

	mu        sync.Mutex
	servers   []string
	fetched   time.Time
	preferred int
}

// Option customizes a Client.
type Option func(*Client)

// WithBaseURLs replaces server discovery with fixed API roots (tests and the
// BLACKHOLECAST_RADIO_BROWSER_URL override), tried in order.
func WithBaseURLs(urls ...string) Option {
	return func(c *Client) {
		c.static = nil
		for _, u := range urls {
			c.static = append(c.static, strings.TrimRight(u, "/"))
		}
	}
}

// WithResolver replaces the DNS discovery of server hosts (tests). It returns
// host names; the client adds the https scheme.
func WithResolver(f func(ctx context.Context) ([]string, error)) Option {
	return func(c *Client) { c.resolve = f }
}

// WithUserAgent sets the User-Agent header.
func WithUserAgent(ua string) Option { return func(c *Client) { c.userAgent = ua } }

// WithTimeout sets the per-server request timeout (default DefaultTimeout).
func WithTimeout(d time.Duration) Option { return func(c *Client) { c.http.Timeout = d } }

// WithClock injects the time source of the server list cache (tests).
func WithClock(now func() time.Time) Option { return func(c *Client) { c.now = now } }

// New builds a client.
func New(opts ...Option) *Client {
	c := &Client{
		userAgent: "BlackholeCast-Server/dev",
		http: &http.Client{
			Timeout:       DefaultTimeout,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
		now:     time.Now,
		resolve: lookupServers,
	}
	for _, o := range opts {
		o(c)
	}
	return c
}

// lookupServers resolves DiscoveryHost and reverse-resolves each address to a
// server name, keeping only names under radio-browser.info.
func lookupServers(ctx context.Context) ([]string, error) {
	addrs, err := net.DefaultResolver.LookupHost(ctx, DiscoveryHost)
	if err != nil {
		return nil, err
	}
	var hosts []string
	seen := map[string]bool{}
	for _, a := range addrs {
		names, err := net.DefaultResolver.LookupAddr(ctx, a)
		if err != nil {
			continue
		}
		for _, n := range names {
			n = strings.ToLower(strings.TrimSuffix(n, "."))
			if strings.HasSuffix(n, hostSuffix) && !seen[n] {
				seen[n] = true
				hosts = append(hosts, n)
			}
		}
	}
	return hosts, nil
}

// serverList returns the API roots to try, the last one that worked first.
// The discovered list is kept for serverListTTL and shuffled when fetched, so
// instances spread over the servers; if discovery fails the old list is kept,
// and with none the round-robin name is used.
func (c *Client) serverList(ctx context.Context) []string {
	if len(c.static) > 0 {
		return rotate(c.static, c.preferredIndex(len(c.static)))
	}
	c.mu.Lock()
	fresh := len(c.servers) > 0 && c.now().Sub(c.fetched) < serverListTTL
	c.mu.Unlock()
	if !fresh {
		hosts, err := c.resolve(ctx)
		c.mu.Lock()
		switch {
		case err == nil && len(hosts) > 0:
			rand.Shuffle(len(hosts), func(i, j int) { hosts[i], hosts[j] = hosts[j], hosts[i] })
			c.servers = make([]string, len(hosts))
			for i, h := range hosts {
				c.servers[i] = "https://" + h
			}
			c.fetched, c.preferred = c.now(), 0
		case len(c.servers) == 0:
			c.servers = []string{"https://" + DiscoveryHost}
			c.fetched, c.preferred = c.now(), 0
		default:
			c.fetched = c.now() // keep the old list, ask again later
		}
		c.mu.Unlock()
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	return rotate(c.servers, c.preferred%len(c.servers))
}

func (c *Client) preferredIndex(n int) int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.preferred % n
}

func rotate(s []string, from int) []string {
	out := make([]string, 0, len(s))
	out = append(out, s[from:]...)
	return append(out, s[:from]...)
}

// markGood remembers the server that answered, to try it first next time.
func (c *Client) markGood(base string) {
	list := c.static
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.static) == 0 {
		list = c.servers
	}
	for i, s := range list {
		if s == base {
			c.preferred = i
		}
	}
}

// get asks the servers in turn (at most maxAttempts) until one answers 200
// with a JSON array. A caller that went away stops it at once.
func (c *Client) get(ctx context.Context, path string, query url.Values) ([]rawStation, error) {
	var last error = &Error{category: "network"}
	servers := c.serverList(ctx)
	for i, base := range servers {
		if i == maxAttempts {
			break
		}
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		out, err := c.once(ctx, base, path, query)
		if err == nil {
			c.markGood(base)
			return out, nil
		}
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		last = err
	}
	return nil, last
}

func (c *Client) once(ctx context.Context, base, path string, query url.Values) ([]rawStation, error) {
	u := base + path
	if len(query) > 0 {
		u += "?" + query.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, &Error{category: "network"}
	}
	req.Header.Set("User-Agent", c.userAgent)
	req.Header.Set("Accept", "application/json")
	resp, err := c.http.Do(req)
	if err != nil {
		var ne net.Error
		if errors.Is(err, context.DeadlineExceeded) || (errors.As(err, &ne) && ne.Timeout()) {
			return nil, &Error{category: "timeout"}
		}
		return nil, &Error{category: "network"}
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, &Error{category: fmt.Sprintf("status %d", resp.StatusCode)}
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxResponseBytes+1))
	if err != nil {
		var ne net.Error
		if errors.Is(err, context.DeadlineExceeded) || (errors.As(err, &ne) && ne.Timeout()) {
			return nil, &Error{category: "timeout"}
		}
		return nil, &Error{category: "network"}
	}
	var out []rawStation
	// null unmarshals without error to a nil slice: only an array is an answer.
	if len(body) > maxResponseBytes || json.Unmarshal(body, &out) != nil || out == nil {
		return nil, &Error{category: "decode"}
	}
	return out, nil
}

// Search finds stations by name, most popular first, with the optional
// country, language and tag filters. Broken stations are asked away upstream
// and dropped again here (see the Station rules).
func (c *Client) Search(ctx context.Context, p SearchParams) ([]Station, error) {
	q := url.Values{}
	q.Set("name", p.Name)
	if p.CountryCode != "" {
		q.Set("countrycode", p.CountryCode)
	}
	if p.Language != "" {
		q.Set("language", p.Language)
	}
	if p.Tag != "" {
		q.Set("tag", p.Tag)
	}
	return c.list(ctx, q, p.Limit)
}

// Popular returns the most popular stations of a country (ISO 3166-1 alpha-2,
// upper case) by radio-browser's click ranking.
func (c *Client) Popular(ctx context.Context, countryCode string, limit int) ([]Station, error) {
	q := url.Values{}
	q.Set("countrycode", countryCode)
	return c.list(ctx, q, limit)
}

func (c *Client) list(ctx context.Context, q url.Values, limit int) ([]Station, error) {
	q.Set("order", "clickcount")
	q.Set("reverse", "true")
	q.Set("hidebroken", "true")
	q.Set("limit", strconv.Itoa(limit))
	raw, err := c.get(ctx, "/json/stations/search", q)
	if err != nil {
		return nil, err
	}
	return mapStations(raw), nil
}

// ErrNotFound is returned by ByID for an id radio-browser does not know, or
// whose station does not pass the filters.
var ErrNotFound = errors.New("radiobrowser: station not found")

// ByID returns one station by its stationuuid. id must be a valid UUID; the
// caller checks.
func (c *Client) ByID(ctx context.Context, id string) (*Station, error) {
	raw, err := c.get(ctx, "/json/stations/byuuid/"+url.PathEscape(id), nil)
	if err != nil {
		return nil, err
	}
	st := mapStations(raw)
	if len(st) == 0 {
		return nil, ErrNotFound
	}
	return &st[0], nil
}
