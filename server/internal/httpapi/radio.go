package httpapi

import (
	"bytes"
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"blackholecast/server/internal/radiobrowser"
)

// RadioSource reads live radio stations (radio-browser.info).
// *radiobrowser.Client implements it.
type RadioSource interface {
	Search(ctx context.Context, p radiobrowser.SearchParams) ([]radiobrowser.Station, error)
	Popular(ctx context.Context, countryCode string, limit int) ([]radiobrowser.Station, error)
	ByID(ctx context.Context, id string) (*radiobrowser.Station, error)
}

// WithRadio enables the /v1/radio/* routes. Without it they answer 503
// radio_unavailable.
func WithRadio(s RadioSource) Option { return func(c *config) { c.radio = s } }

// curatedRadioJSON is the curated station list: an array of stations with
// their official stream URL and the page each one was taken from. Edit it by
// pull request; it ships with the server.
//
//go:embed curated_radio.json
var curatedRadioJSON []byte

const (
	defaultRadioLimit = 20
	maxRadioLimit     = 50
	maxRadioTagRunes  = 50
	maxRadioNameRunes = 100
	// popularPool is how many popular stations of a country are asked from
	// radio-browser (cached per country): enough to rank the stations of the
	// app language first and still fill a screen.
	popularPool = 100

	radioSearchCacheTTL  = 5 * time.Minute
	radioPopularCacheTTL = time.Hour
	radioByIDCacheTTL    = time.Hour
	radioByIDMissTTL     = time.Hour
)

var (
	radioCountry  = regexp.MustCompile(`^[A-Za-z]{2}$`)
	radioLanguage = regexp.MustCompile(`^[a-z]{2,30}$`)
	radioUUID     = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	radioCurated  = regexp.MustCompile(`^curated:[a-z0-9]+(-[a-z0-9]+)*$`)
)

// radioStation is the RadioStation schema of the API.
type radioStation struct {
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	StreamURL   string   `json:"streamUrl"`
	Homepage    *string  `json:"homepage"`
	Favicon     *string  `json:"favicon"`
	CountryCode *string  `json:"countryCode"`
	Languages   []string `json:"languages"`
	Tags        []string `json:"tags"`
	Codec       *string  `json:"codec"`
	Bitrate     *int     `json:"bitrate"`
	HLS         bool     `json:"hls"`
	Curated     bool     `json:"curated"`
}

type radioStationsResponse struct {
	Stations []radioStation `json:"stations"`
}

// stationsBody is the answer of the list endpoints: stations is always an
// array, never null.
func stationsBody(v []radioStation) radioStationsResponse {
	if v == nil {
		v = []radioStation{}
	}
	return radioStationsResponse{Stations: v}
}

func toRadioStation(s radiobrowser.Station) radioStation {
	return radioStation{
		ID: s.ID, Name: s.Name, StreamURL: s.StreamURL, Homepage: s.Homepage, Favicon: s.Favicon,
		CountryCode: s.CountryCode, Languages: nonNil(s.Languages), Tags: nonNil(s.Tags),
		Codec: s.Codec, Bitrate: s.Bitrate, HLS: s.HLS,
	}
}

func nonNil(s []string) []string {
	if s == nil {
		return []string{}
	}
	return s
}

// curatedEntry is one object of curated_radio.json.
type curatedEntry struct {
	ID        string   `json:"id"`        // stationuuid when radio-browser has the station, else "curated:<slug>"
	Country   string   `json:"country"`   // ISO 3166-1 alpha-2, upper case
	Name      string   `json:"name"`      // station name
	StreamURL string   `json:"streamUrl"` // official stream URL
	Homepage  string   `json:"homepage"`  // optional
	Favicon   string   `json:"favicon"`   // optional, https
	Source    string   `json:"source"`    // page the stream URL was taken from
	Languages []string `json:"languages"` // lower-case language codes
	Tags      []string `json:"tags"`
}

// parseCuratedRadio reads and validates the curated list: unknown fields,
// missing or malformed values, a bad URL or a repeated id are errors.
func parseCuratedRadio(data []byte) ([]radioStation, error) {
	var entries []curatedEntry
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&entries); err != nil {
		return nil, err
	}
	if entries == nil {
		return nil, errors.New("the list must be a JSON array, not null")
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		return nil, errors.New("trailing data after the list")
	}
	seen := map[string]bool{}
	out := make([]radioStation, 0, len(entries))
	for i, e := range entries {
		bad := func(msg string) error { return fmt.Errorf("entry %d (%q): %s", i, e.Name, msg) }
		switch {
		case !radioUUID.MatchString(e.ID) && !(radioCurated.MatchString(e.ID) && len(e.ID) <= 80):
			return nil, bad("id must be a lower-case stationuuid or curated:<slug>")
		case seen[e.ID]:
			return nil, bad("repeated id")
		case !radioCountry.MatchString(e.Country) || e.Country != strings.ToUpper(e.Country):
			return nil, bad("country must be an upper-case ISO 3166-1 alpha-2 code")
		case strings.TrimSpace(e.Name) != e.Name || e.Name == "" || utf8.RuneCountInString(e.Name) > maxRadioNameRunes:
			return nil, bad("name must be 1 to 100 characters with no surrounding space")
		case !validFeedURL(e.StreamURL):
			return nil, bad("streamUrl must be an http(s) URL")
		case !validFeedURL(e.Source):
			return nil, bad("source must be an http(s) URL")
		case e.Homepage != "" && !validFeedURL(e.Homepage):
			return nil, bad("homepage must be an http(s) URL")
		case e.Favicon != "" && !(validFeedURL(e.Favicon) && strings.HasPrefix(strings.ToLower(e.Favicon), "https://")):
			return nil, bad("favicon must be an https URL")
		}
		for _, l := range e.Languages {
			if !radioLanguage.MatchString(l) {
				return nil, bad("languages must be lower-case language codes")
			}
		}
		seen[e.ID] = true
		s := radioStation{
			ID: e.ID, Name: e.Name, StreamURL: e.StreamURL, CountryCode: &e.Country,
			Languages: nonNil(e.Languages), Tags: nonNil(e.Tags), Curated: true,
		}
		if u, err := url.Parse(e.StreamURL); err == nil {
			s.HLS = strings.HasSuffix(strings.ToLower(u.Path), ".m3u8")
		}
		if e.Homepage != "" {
			s.Homepage = &e.Homepage
		}
		if e.Favicon != "" {
			s.Favicon = &e.Favicon
		}
		out = append(out, s)
	}
	return out, nil
}

// loadCuratedRadio parses the list and panics on a malformed one: the file is
// part of the binary and a test parses it (like loadCuratedHome).
func loadCuratedRadio(data []byte) []radioStation {
	out, err := parseCuratedRadio(data)
	if err != nil {
		panic("httpapi: curated_radio.json: " + err.Error())
	}
	return out
}

type radioHandler struct {
	cfg         config
	limit       *rateLimiter
	search      *flightCache[[]radioStation]
	popular     *flightCache[[]radioStation] // a country's popular stations, unranked
	byID        *flightCache[*radioStation]  // nil value: unknown station
	curated     []radioStation               // file order
	curatedByID map[string]radioStation
}

func registerRadioRoutes(mux *http.ServeMux, cfg config) {
	data := cfg.radioData
	if data == nil {
		data = curatedRadioJSON
	}
	guard := newLabeledFetchGuard(cfg, "radio")
	h := &radioHandler{
		cfg:         cfg,
		limit:       newRateLimiter(cfg.rateLimit, cfg.rateWindow, cfg.now),
		search:      newFlightCache[[]radioStation]("radio-search", cfg.cacheSize, cfg.now, guard),
		popular:     newFlightCache[[]radioStation]("radio-popular", cfg.cacheSize, cfg.now, guard),
		byID:        newFlightCache[*radioStation]("radio-station", cfg.cacheSize, cfg.now, guard),
		curated:     loadCuratedRadio(data),
		curatedByID: map[string]radioStation{},
	}
	for _, s := range h.curated {
		h.curatedByID[s.ID] = s
	}
	mux.HandleFunc("GET /v1/radio/search", limitedQuery(cfg, h.limit, h.serveSearch))
	mux.HandleFunc("GET /v1/radio/featured", limitedQuery(cfg, h.limit, h.serveFeatured))
	mux.HandleFunc("GET /v1/radio/stations/{id}", limitedQuery(cfg, h.limit, h.serveStation))
}

func (h *radioHandler) ready(w http.ResponseWriter) bool {
	if h.cfg.radio == nil {
		writeError(w, http.StatusServiceUnavailable, "radio_unavailable", "radio is not available on this server")
		return false
	}
	return true
}

// respondRadio writes a cache answer. A failure is a 503 (already logged once
// by the cache, with a fixed category); a caller that went away is not one.
func respondRadio[V any](h *radioHandler, w http.ResponseWriter, r *http.Request, v V, stale bool, err error, body func(V) any) {
	if err != nil {
		if r.Context().Err() != nil {
			h.cfg.logger.Debug("radio canceled by client")
			return
		}
		writeError(w, http.StatusServiceUnavailable, "radio_upstream_failed", "radio provider failed")
		return
	}
	if stale {
		w.Header().Set("X-Cache", "stale")
	}
	b := body(v)
	if b == nil {
		writeError(w, http.StatusNotFound, "not_found", "unknown station")
		return
	}
	writeJSON(w, http.StatusOK, b)
}

// radioLimit reads the optional limit parameter (1 to 50, default 20).
func radioLimit(w http.ResponseWriter, query url.Values) (int, bool) {
	if _, present := query["limit"]; !present {
		return defaultRadioLimit, true
	}
	n, err := strconv.Atoi(query.Get("limit"))
	if err != nil || n < 1 || n > maxRadioLimit {
		badRequest(w, "limit must be an integer between 1 and "+strconv.Itoa(maxRadioLimit))
		return 0, false
	}
	return n, true
}

// radioCountryParam reads a country code parameter (upper-cased). An empty
// value is allowed only when optional.
func radioCountryParam(w http.ResponseWriter, query url.Values, optional bool) (string, bool) {
	c := strings.TrimSpace(query.Get("country"))
	if c == "" && optional {
		return "", true
	}
	if !radioCountry.MatchString(c) {
		badRequest(w, "country must be an ISO 3166-1 alpha-2 code")
		return "", false
	}
	return strings.ToUpper(c), true
}

// radioLanguageParam reads the optional language parameter: a language code
// (en, es, ca...) or a language name, lower-cased.
func radioLanguageParam(w http.ResponseWriter, query url.Values) (string, bool) {
	l := strings.ToLower(strings.TrimSpace(query.Get("language")))
	if l != "" && !radioLanguage.MatchString(l) {
		badRequest(w, "language must be a language code such as en, es or ca")
		return "", false
	}
	return l, true
}

func (h *radioHandler) serveSearch(w http.ResponseWriter, r *http.Request, query url.Values) {
	if !single(query, "q", "country", "language", "tag", "limit") {
		badRequest(w, "repeated query parameters")
		return
	}
	q := strings.Join(strings.Fields(query.Get("q")), " ")
	if n := utf8.RuneCountInString(q); n < 1 || n > maxQueryRunes || !utf8.ValidString(q) {
		badRequest(w, "q must be between 1 and 200 characters")
		return
	}
	country, ok := radioCountryParam(w, query, true)
	if !ok {
		return
	}
	language, ok := radioLanguageParam(w, query)
	if !ok {
		return
	}
	tag := strings.ToLower(strings.Join(strings.Fields(query.Get("tag")), " "))
	if utf8.RuneCountInString(tag) > maxRadioTagRunes || !utf8.ValidString(tag) || strings.IndexFunc(tag, unicode.IsControl) >= 0 {
		badRequest(w, "tag must be at most 50 characters")
		return
	}
	limit, ok := radioLimit(w, query)
	if !ok || !h.ready(w) {
		return
	}
	key := strings.Join([]string{strings.ToLower(q), country, language, tag, strconv.Itoa(limit)}, "\x00")
	v, stale, err := h.search.do(r.Context(), key, func(ctx context.Context) ([]radioStation, time.Duration, error) {
		found, err := h.cfg.radio.Search(ctx, radiobrowser.SearchParams{
			Name: q, CountryCode: country, Language: radiobrowser.LanguageName(language), Tag: tag,
			Limit: min(2*limit, 100), // room for the stations the filters drop
		})
		if err != nil {
			return nil, 0, err
		}
		out := make([]radioStation, 0, len(found))
		for _, s := range found {
			out = append(out, h.withCurated(toRadioStation(s)))
		}
		out = dedupeStreams(out)
		return out[:min(len(out), limit)], radioSearchCacheTTL, nil
	})
	respondRadio(h, w, r, v, stale, err, func(v []radioStation) any { return stationsBody(v) })
}

// withCurated returns the curated entry when the station is one of them, so
// an id always carries the same data whichever endpoint it came from.
func (h *radioHandler) withCurated(s radioStation) radioStation {
	if c, ok := h.curatedByID[s.ID]; ok {
		return c
	}
	return s
}

func (h *radioHandler) serveFeatured(w http.ResponseWriter, r *http.Request, query url.Values) {
	if !single(query, "country", "language", "limit") {
		badRequest(w, "repeated query parameters")
		return
	}
	country, ok := radioCountryParam(w, query, false)
	if !ok {
		return
	}
	language, ok := radioLanguageParam(w, query)
	if !ok {
		return
	}
	limit, ok := radioLimit(w, query)
	if !ok || !h.ready(w) {
		return
	}
	var cur []radioStation
	skip := map[string]bool{} // ids and streams of every curated station, never repeated below
	for _, s := range h.curated {
		skip[s.ID], skip[streamKey(s.StreamURL)] = true, true
		if s.CountryCode != nil && *s.CountryCode == country {
			cur = append(cur, s)
		}
	}
	out := rankByLanguage(cur, language)
	stale := false
	if len(out) < limit {
		popular, st, err := h.popular.do(r.Context(), country, func(ctx context.Context) ([]radioStation, time.Duration, error) {
			found, err := h.cfg.radio.Popular(ctx, country, popularPool)
			if err != nil {
				return nil, 0, err
			}
			list := make([]radioStation, 0, len(found))
			for _, s := range found {
				list = append(list, toRadioStation(s))
			}
			return dedupeStreams(list), radioPopularCacheTTL, nil
		})
		if err != nil {
			respondRadio(h, w, r, popular, false, err, func([]radioStation) any { return nil })
			return
		}
		stale = st
		rest := make([]radioStation, 0, len(popular))
		for _, s := range popular {
			if !skip[s.ID] && !skip[streamKey(s.StreamURL)] {
				rest = append(rest, s)
			}
		}
		out = append(out, rankByLanguage(rest, language)...)
	}
	out = out[:min(len(out), limit)]
	respondRadio(h, w, r, out, stale, nil, func(v []radioStation) any { return stationsBody(v) })
}

func (h *radioHandler) serveStation(w http.ResponseWriter, r *http.Request, _ url.Values) {
	id := r.PathValue("id")
	if radioUUID.MatchString(strings.ToLower(id)) {
		id = strings.ToLower(id)
	} else if !radioCurated.MatchString(id) || len(id) > 80 {
		badRequest(w, "id must be a station id")
		return
	}
	if !h.ready(w) {
		return
	}
	if c, ok := h.curatedByID[id]; ok {
		writeJSON(w, http.StatusOK, c)
		return
	}
	if !radioUUID.MatchString(id) { // an unknown curated: id
		writeError(w, http.StatusNotFound, "not_found", "unknown station")
		return
	}
	v, stale, err := h.byID.do(r.Context(), id, func(ctx context.Context) (*radioStation, time.Duration, error) {
		s, err := h.cfg.radio.ByID(ctx, id)
		if errors.Is(err, radiobrowser.ErrNotFound) {
			return nil, radioByIDMissTTL, nil
		}
		if err != nil {
			return nil, 0, err
		}
		out := toRadioStation(*s)
		return &out, radioByIDCacheTTL, nil
	})
	respondRadio(h, w, r, v, stale, err, func(v *radioStation) any {
		if v == nil {
			return nil
		}
		return v
	})
}

// rankByLanguage puts the stations that carry the language first, keeping the
// order inside both parts. An empty language keeps the order as is.
func rankByLanguage(in []radioStation, language string) []radioStation {
	out := append([]radioStation(nil), in...)
	if language != "" {
		sort.SliceStable(out, func(i, j int) bool {
			return radiobrowser.HasLanguage(out[i].Languages, language) && !radiobrowser.HasLanguage(out[j].Languages, language)
		})
	}
	return out
}

// streamKey identifies a stream by host, port and path, ignoring the scheme
// and the default port, so the http and https entries of one stream match.
func streamKey(raw string) string {
	u, err := url.Parse(raw)
	if err != nil {
		return raw
	}
	host := strings.ToLower(u.Hostname())
	if p := u.Port(); p != "" && !(p == "80" && u.Scheme == "http") && !(p == "443" && u.Scheme == "https") {
		host += ":" + p
	}
	return host + u.EscapedPath() + "?" + u.RawQuery
}

// dedupeStreams keeps one station per stream, at the position of the first,
// preferring the https one (and a curated one over any other).
func dedupeStreams(in []radioStation) []radioStation {
	at := map[string]int{}
	out := make([]radioStation, 0, len(in))
	for _, s := range in {
		k := streamKey(s.StreamURL)
		i, dup := at[k]
		if !dup {
			at[k] = len(out)
			out = append(out, s)
			continue
		}
		if !out[i].Curated && strings.HasPrefix(out[i].StreamURL, "http://") && strings.HasPrefix(s.StreamURL, "https://") {
			out[i] = s
		}
	}
	return out
}
