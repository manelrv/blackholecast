package podcastindex

import (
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
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+path+"?"+params.Encode(), nil)
	if err != nil {
		return fmt.Errorf("%w: build request", ErrUpstream)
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

// Trending calls GET /podcasts/trending?max=&lang=&cat=, dropping entries that
// are not podcasts with an http(s) feed URL and de-duplicating by feed URL.
// langs and cat are omitted when empty.
func (c *Client) Trending(ctx context.Context, langs []string, cat string, max int) ([]DiscoverPodcast, error) {
	params := url.Values{}
	params.Set("max", strconv.Itoa(max))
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
	out := make([]DiscoverPodcast, 0, len(body.Feeds))
	seen := make(map[string]struct{}, len(body.Feeds))
	for _, f := range body.Feeds {
		p, ok := f.podcast()
		if !ok {
			continue
		}
		if _, dup := seen[p.FeedURL]; dup {
			continue
		}
		seen[p.FeedURL] = struct{}{}
		out = append(out, p)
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
	var body struct {
		Feed json.RawMessage `json:"feed"`
	}
	params := url.Values{}
	params.Set("guid", guid)
	err := c.getJSON(ctx, "/podcasts/byguid", params, &body)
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
