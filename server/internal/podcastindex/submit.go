package podcastindex

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
)

// FeedKnown calls GET /podcasts/byfeedurl?url=<feedURL> and reports whether
// Podcast Index already indexes the feed. Only two envelopes are understood:
// a true status with a non-empty feed object (known) and a false status
// (not found; upstream sends `"feed":[]` and a description). Everything else
// (a true status without a feed object, a missing or odd status, undecodable
// JSON) is an upstream failure, so a caller never adds a feed on a guess.
func (c *Client) FeedKnown(ctx context.Context, feedURL string) (bool, error) {
	params := url.Values{"url": {feedURL}}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+"/podcasts/byfeedurl?"+params.Encode(), nil)
	if err != nil {
		return false, fmt.Errorf("%w: build request", ErrUpstream)
	}
	c.sign(req)
	resp, err := c.send(req)
	if err != nil {
		return false, err
	}
	defer resp.Body.Close()
	var env struct {
		Status json.RawMessage `json:"status"`
		Feed   json.RawMessage `json:"feed"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxResponseBytes)).Decode(&env); err != nil {
		return false, errDecode
	}
	switch {
	case statusIsFalse(env.Status):
		return false, nil
	case !statusIsTrue(env.Status):
		return false, errDecode
	}
	var obj map[string]json.RawMessage
	if len(env.Feed) == 0 || env.Feed[0] != '{' || json.Unmarshal(env.Feed, &obj) != nil || len(obj) == 0 {
		return false, errDecode
	}
	return true, nil
}

// statusIsFalse accepts the documented string "false" and a JSON false.
func statusIsFalse(raw json.RawMessage) bool {
	switch string(raw) {
	case `"false"`, `false`:
		return true
	}
	return false
}

// AddFeed calls POST /add/byfeedurl?url=<feedURL>, which needs a read-write
// key. A response whose status is not true is an upstream failure.
func (c *Client) AddFeed(ctx context.Context, feedURL string) error {
	params := url.Values{"url": {feedURL}}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.baseURL+"/add/byfeedurl?"+params.Encode(), nil)
	if err != nil {
		return fmt.Errorf("%w: build request", ErrUpstream)
	}
	c.sign(req)
	resp, err := c.send(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	var env struct {
		Status json.RawMessage `json:"status"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxResponseBytes)).Decode(&env); err != nil || !statusIsTrue(env.Status) {
		return errDecode
	}
	return nil
}

// Submitter looks feeds up with a read client and adds them with a
// read-write client.
type Submitter struct{ read, write *Client }

// NewSubmitter pairs the lookup client (read key) with the add client
// (read-write key). They may be the same client.
func NewSubmitter(read, write *Client) *Submitter { return &Submitter{read: read, write: write} }

// FeedKnown reports whether the feed is already indexed (read client).
func (s *Submitter) FeedKnown(ctx context.Context, feedURL string) (bool, error) {
	return s.read.FeedKnown(ctx, feedURL)
}

// AddFeed submits the feed (read-write client).
func (s *Submitter) AddFeed(ctx context.Context, feedURL string) error {
	return s.write.AddFeed(ctx, feedURL)
}
