package podcastindex

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

// ErrNotFound means Podcast Index does not know the requested podcast.
var ErrNotFound = errors.New("podcastindex: not found")

// Category is a Podcast Index category.
type Category struct {
	ID   int
	Name string
}

// DiscoverPodcast is a podcast as listed by trending and byguid.
type DiscoverPodcast struct {
	FeedURL     string
	Title       string
	Author      *string
	Artwork     *string
	Language    *string
	Categories  []Category
	PodcastGUID *string
	TrendScore  *float64
}

// PersonEpisode is one episode credited to a person.
type PersonEpisode struct {
	GUID            string
	Title           string
	EnclosureURL    *string
	DatePublished   *int64
	DurationSeconds *int
	Image           *string
	FeedID          int64
	FeedTitle       *string
	FeedURL         *string
	FeedImage       *string
	FeedLanguage    *string
}

// getJSON signs and sends GET path?params and decodes the envelope into v. A
// body that is not JSON, or whose status is not true, is errDecode.
func (c *Client) getJSON(ctx context.Context, path string, params url.Values, v any) error {
	return c.doJSON(ctx, http.MethodGet, path, params, nil, v)
}

// doJSON signs and sends method path?params (with body as its JSON payload
// when not nil) and decodes the envelope into v, as getJSON.
func (c *Client) doJSON(ctx context.Context, method, path string, params url.Values, body []byte, v any) error {
	var rd io.Reader
	if body != nil {
		rd = bytes.NewReader(body)
	}
	req, err := http.NewRequestWithContext(ctx, method, c.baseURL+path+"?"+params.Encode(), rd)
	if err != nil {
		return fmt.Errorf("%w: build request", ErrUpstream)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	c.sign(req)
	resp, err := c.send(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	var raw json.RawMessage
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxResponseBytes)).Decode(&raw); err != nil {
		return errDecode
	}
	var env struct {
		Status json.RawMessage `json:"status"`
	}
	if json.Unmarshal(raw, &env) != nil || !statusIsTrue(env.Status) || json.Unmarshal(raw, v) != nil {
		return errDecode
	}
	return nil
}

type discoverFeed struct {
	URL         string            `json:"url"`
	Title       string            `json:"title"`
	Author      string            `json:"author"`
	Image       string            `json:"image"`
	Artwork     string            `json:"artwork"`
	Language    string            `json:"language"`
	Medium      string            `json:"medium"`
	PodcastGUID string            `json:"podcastGuid"`
	TrendScore  *float64          `json:"trendScore"`
	Categories  map[string]string `json:"categories"`

	// Unix seconds of the newest episode (trending); 0 when absent.
	NewestItemPublishTime int64 `json:"newestItemPublishTime"`
	EpisodeCount          int   `json:"episodeCount"` // batch/byguid
}

// podcast maps a feed; ok is false for entries that are not podcasts with an
// http(s) feed URL (medium set and not "podcast").
func (f discoverFeed) podcast() (DiscoverPodcast, bool) {
	if !isHTTPURL(f.URL) || (f.Medium != "" && f.Medium != "podcast") {
		return DiscoverPodcast{}, false
	}
	art := f.Artwork
	if art == "" {
		art = f.Image
	}
	cats := make([]Category, 0, len(f.Categories))
	for id, name := range f.Categories {
		if n, err := strconv.Atoi(id); err == nil {
			cats = append(cats, Category{ID: n, Name: name})
		}
	}
	sort.Slice(cats, func(i, j int) bool { return cats[i].ID < cats[j].ID })
	return DiscoverPodcast{
		FeedURL: f.URL, Title: f.Title, Author: nonEmpty(f.Author), Artwork: nonEmpty(art),
		Language: nonEmpty(f.Language), Categories: cats, PodcastGUID: nonEmpty(f.PodcastGUID), TrendScore: f.TrendScore,
	}, true
}

const (
	// trendingMaxAge: a trending podcast is kept only if its newest episode is
	// at most this old.
	trendingMaxAge = 30 * 24 * time.Hour
	// trendingMinEpisodes: ... and it has at least this many episodes.
	trendingMinEpisodes = 10
	// trendingOverfetch is how many times max entries are asked upstream, as
	// the quality filter drops many; trendingFetchCap bounds the ask.
	trendingOverfetch = 4
	trendingFetchCap  = 200
)

// trendingNotCat is sent as `notcat`: Religion & Spirituality (Buddhism 60,
// Christianity 61, Hinduism 62, Islam 63, Judaism 64, Religion 65,
// Spirituality 66) and Kids & Family (Kids 36, Family 37, Parenting 38,
// Pets 39, Animals 40, Stories 41). Podcast Index's category ids come from
// the podcast namespace categories.json
// (https://github.com/Podcastindex-org/podcast-namespace/blob/main/categories.json),
// which lists each word of a subcategory name ("Pets & Animals") separately.
const trendingNotCat = "36,37,38,39,40,41,60,61,62,63,64,65,66"

// Trending calls GET /podcasts/trending?max=&lang=&cat=&notcat=, dropping
// entries that are not podcasts with an http(s) feed URL and de-duplicating by
// feed URL. langs and cat are omitted when empty.
//
// Quality filter: of an over-fetched list only the entries with a podcast GUID
// whose newest episode is at most 30 days old (by the client clock) and that
// have at least 10 episodes (one POST /podcasts/batch/byguid for all of them)
// are kept, in upstream order, at most max. A failed batch lookup fails the
// whole call (an unfiltered list would break the contract; the caller falls
// back to its stale answer).
func (c *Client) Trending(ctx context.Context, langs []string, cat string, max int) ([]DiscoverPodcast, error) {
	params := url.Values{}
	params.Set("max", strconv.Itoa(min(max*trendingOverfetch, trendingFetchCap)))
	params.Set("notcat", trendingNotCat)
	if len(langs) > 0 {
		params.Set("lang", strings.Join(langs, ","))
	}
	if cat != "" {
		params.Set("cat", cat)
	}
	var body struct {
		Feeds []discoverFeed `json:"feeds"`
	}
	if err := c.getJSON(ctx, "/podcasts/trending", params, &body); err != nil {
		return nil, err
	}
	if body.Feeds == nil {
		return nil, errDecode
	}
	cutoff := c.now().Add(-trendingMaxAge).Unix()
	cands := make([]DiscoverPodcast, 0, len(body.Feeds))
	seen := make(map[string]struct{}, len(body.Feeds))
	for _, f := range body.Feeds {
		p, ok := f.podcast()
		if !ok || p.PodcastGUID == nil || f.NewestItemPublishTime < cutoff {
			continue
		}
		if _, dup := seen[p.FeedURL]; dup {
			continue
		}
		seen[p.FeedURL] = struct{}{}
		cands = append(cands, p)
	}
	if len(cands) == 0 {
		return []DiscoverPodcast{}, nil
	}
	counts, err := c.episodeCounts(ctx, cands)
	if err != nil {
		return nil, err
	}
	out := make([]DiscoverPodcast, 0, max)
	for _, p := range cands {
		if len(out) == max {
			break
		}
		if counts[*p.PodcastGUID] >= trendingMinEpisodes {
			out = append(out, p)
		}
	}
	return out, nil
}

// episodeCounts calls POST /podcasts/batch/byguid with the GUIDs of ps and
// returns the episode count of each GUID Podcast Index knows.
func (c *Client) episodeCounts(ctx context.Context, ps []DiscoverPodcast) (map[string]int, error) {
	guids := make([]string, 0, len(ps))
	for _, p := range ps {
		guids = append(guids, *p.PodcastGUID)
	}
	payload, err := json.Marshal(guids)
	if err != nil {
		return nil, errDecode
	}
	var body struct {
		Feeds []discoverFeed `json:"feeds"`
	}
	if err := c.doJSON(ctx, http.MethodPost, "/podcasts/batch/byguid", url.Values{}, payload, &body); err != nil {
		return nil, err
	}
	if body.Feeds == nil {
		return nil, errDecode
	}
	out := make(map[string]int, len(body.Feeds))
	for _, f := range body.Feeds {
		out[f.PodcastGUID] = f.EpisodeCount
	}
	return out, nil
}

// newFeedsWindow is how many of the newest feeds NewShows asks for: Podcast
// Index cannot filter recent/newfeeds by language, so the language is applied
// here and a window larger than max is needed to have enough left.
const newFeedsWindow = 500

// NewShows calls GET /recent/newfeeds and keeps the podcasts with a title and
// an http(s) feed URL, de-duplicated by feed URL, whose language (its primary
// subtag) is one of langs (any language when langs is empty; a feed that
// states none only then), newest first as upstream orders them, at most max.
func (c *Client) NewShows(ctx context.Context, langs []string, max int) ([]DiscoverPodcast, error) {
	params := url.Values{}
	params.Set("max", strconv.Itoa(newFeedsWindow))
	var body struct {
		Feeds []discoverFeed `json:"feeds"`
	}
	if err := c.getJSON(ctx, "/recent/newfeeds", params, &body); err != nil {
		return nil, err
	}
	if body.Feeds == nil {
		return nil, errDecode
	}
	want := make(map[string]struct{}, len(langs))
	for _, l := range langs {
		want[l] = struct{}{}
	}
	out := make([]DiscoverPodcast, 0, max)
	seen := make(map[string]struct{}, len(body.Feeds))
	for _, f := range body.Feeds {
		if len(out) == max {
			break
		}
		p, ok := f.podcast()
		if !ok || strings.TrimSpace(p.Title) == "" {
			continue
		}
		if len(want) > 0 {
			primary, _, _ := strings.Cut(strings.ToLower(strings.ReplaceAll(f.Language, "_", "-")), "-")
			if _, in := want[primary]; !in {
				continue
			}
		}
		if _, dup := seen[p.FeedURL]; dup {
			continue
		}
		seen[p.FeedURL] = struct{}{}
		out = append(out, p)
	}
	return out, nil
}

// Categories calls GET /categories/list, sorted by id.
func (c *Client) Categories(ctx context.Context) ([]Category, error) {
	var body struct {
		Feeds []struct {
			ID   int    `json:"id"`
			Name string `json:"name"`
		} `json:"feeds"`
	}
	if err := c.getJSON(ctx, "/categories/list", url.Values{}, &body); err != nil {
		return nil, err
	}
	if body.Feeds == nil {
		return nil, errDecode
	}
	out := make([]Category, 0, len(body.Feeds))
	for _, f := range body.Feeds {
		out = append(out, Category{ID: f.ID, Name: f.Name})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out, nil
}

// PodcastByGUID calls GET /podcasts/byguid?guid=. ErrNotFound when Podcast
// Index does not know the GUID (it answers 400 or 404, or an empty feed list,
// then), or the feed is not a podcast with an http(s) feed URL. A null or
// missing feed object is a bad body (errDecode), not an unknown GUID.
func (c *Client) PodcastByGUID(ctx context.Context, guid string) (*DiscoverPodcast, error) {
	return c.lookupFeed(ctx, "/podcasts/byguid", "guid", guid)
}

// PodcastByFeedURL calls GET /podcasts/byfeedurl?url=, answering like
// PodcastByGUID.
func (c *Client) PodcastByFeedURL(ctx context.Context, feedURL string) (*DiscoverPodcast, error) {
	return c.lookupFeed(ctx, "/podcasts/byfeedurl", "url", feedURL)
}

func (c *Client) lookupFeed(ctx context.Context, path, key, value string) (*DiscoverPodcast, error) {
	var body struct {
		Feed json.RawMessage `json:"feed"`
	}
	params := url.Values{}
	params.Set(key, value)
	err := c.getJSON(ctx, path, params, &body)
	var se *statusError
	if errors.As(err, &se) && (se.code == http.StatusBadRequest || se.code == http.StatusNotFound) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	var f discoverFeed
	switch {
	case strings.TrimSpace(string(body.Feed)) == "[]":
		return nil, ErrNotFound
	case strings.TrimSpace(string(body.Feed)) == "null", json.Unmarshal(body.Feed, &f) != nil:
		return nil, errDecode
	}
	p, ok := f.podcast()
	if !ok {
		return nil, ErrNotFound
	}
	return &p, nil
}

// SearchByPerson calls GET /search/byperson?q=&max=: the episodes that credit
// the person.
func (c *Client) SearchByPerson(ctx context.Context, q string, max int) ([]PersonEpisode, error) {
	params := url.Values{}
	params.Set("q", q)
	params.Set("max", strconv.Itoa(max))
	var body struct {
		Items []struct {
			GUID          string `json:"guid"`
			Title         string `json:"title"`
			EnclosureURL  string `json:"enclosureUrl"`
			DatePublished *int64 `json:"datePublished"`
			Duration      *int   `json:"duration"`
			Image         string `json:"image"`
			FeedID        int64  `json:"feedId"`
			FeedTitle     string `json:"feedTitle"`
			FeedURL       string `json:"feedUrl"`
			FeedImage     string `json:"feedImage"`
			FeedLanguage  string `json:"feedLanguage"`
		} `json:"items"`
	}
	if err := c.getJSON(ctx, "/search/byperson", params, &body); err != nil {
		return nil, err
	}
	if body.Items == nil {
		return nil, errDecode
	}
	out := make([]PersonEpisode, 0, len(body.Items))
	for _, it := range body.Items {
		ep := PersonEpisode{
			GUID: it.GUID, Title: it.Title, EnclosureURL: nonEmpty(it.EnclosureURL), DatePublished: it.DatePublished,
			DurationSeconds: it.Duration, Image: nonEmpty(it.Image), FeedID: it.FeedID, FeedTitle: nonEmpty(it.FeedTitle),
			FeedImage: nonEmpty(it.FeedImage), FeedLanguage: nonEmpty(it.FeedLanguage),
		}
		if isHTTPURL(it.FeedURL) {
			ep.FeedURL = &it.FeedURL
		}
		out = append(out, ep)
	}
	return out, nil
}
