package httpapi

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/netip"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"blackholecast/server/internal/store"
)

// Own share links (D55, S3-S6 of odd/tasks/share-links.md). This file is the
// API the app calls (POST /v1/shares, GET /v1/shares/{code}); the pages of the
// share host are in share_page.go and share_cover.go.

// WithShares enables the share routes (the API and the share host) with the
// store that keeps the records. Without it they answer 503 shares_unavailable.
func WithShares(s store.ShareStore) Option { return func(c *config) { c.shares = s } }

// WithShareHost sets the bare host name the share links are on (for example
// share.blackholecast.com). The API builds the links with it and the share
// host pages use it for their absolute URLs; the API needs it to create a
// link, so without it POST and GET /v1/shares answer 503 shares_unavailable.
// Which requests reach the share pages is decided by the caller (see
// admin.HostRouter), not here.
func WithShareHost(host string) Option {
	return func(c *config) { c.shareHost = strings.TrimSuffix(strings.ToLower(strings.TrimSpace(host)), ".") }
}

// ShareLimits are the per-client-IP budgets of the share feature: creating
// links (the only write that is open to every app) and viewing pages and
// covers on the share host (link-preview crawlers share a few addresses, so
// that one is generous).
type ShareLimits struct {
	Create       int
	CreateWindow time.Duration
	View         int
	ViewWindow   time.Duration
}

// DefaultShareLimits are 120 new links per hour (four times one user's share,
// for carrier addresses with many users) and 120 page or cover requests per
// minute for one client IP.
func DefaultShareLimits() ShareLimits {
	return ShareLimits{Create: 120, CreateWindow: time.Hour, View: 120, ViewWindow: time.Minute}
}

// WithShareLimits replaces the share budgets.
func WithShareLimits(l ShareLimits) Option { return func(c *config) { c.shareLimits = l } }

const (
	maxShareBody       = 8 << 10
	maxShareTitleRunes = 200
	maxShareDescRunes  = 300
	maxShareGUIDBytes  = maxGUIDBytes
	maxShareStationID  = 80
	maxShareDuration   = 2 * 86400 // seconds
	maxShareCodeTries  = 5

	// shareCodeLen is the length of a new code. The alphabet has no
	// look-alikes (0 O 1 l I) and no upper case, so a code survives being read
	// aloud or retyped; 31^9 is about 2.6e13 codes.
	shareCodeLen      = 9
	shareCodeAlphabet = "abcdefghjkmnpqrstuvwxyz23456789"
)

// shareCode is what a code looks like (the migration has the same rule).
var shareCode = regexp.MustCompile(`^[a-z0-9]{8,10}$`)

// shareJSON is the Share schema of the API. Fields that do not belong to the
// kind, or are empty, are null.
type shareJSON struct {
	Code         string  `json:"code"`
	URL          string  `json:"url"`
	Kind         string  `json:"kind"`
	FeedURL      *string `json:"feedUrl"`
	EpisodeGUID  *string `json:"episodeGuid"`
	PodcastGUID  *string `json:"podcastGuid"`
	StationID    *string `json:"stationId"`
	Title        string  `json:"title"`
	PodcastTitle *string `json:"podcastTitle"`
	ImageURL     *string `json:"imageUrl"`
	Description  *string `json:"description"`
	// DurationSeconds is the episode length when known, else null.
	DurationSeconds *int `json:"durationSeconds"`
}

func nullable(s string) *string {
	if s == "" {
		return nil
	}
	return &s
}

func (c config) shareURL(code string) string { return "https://" + c.shareHost + "/" + code }

func toShareJSON(cfg config, s store.Share) shareJSON {
	var duration *int
	if s.DurationSeconds > 0 {
		duration = &s.DurationSeconds
	}
	return shareJSON{DurationSeconds: duration,
		Code: s.Code, URL: cfg.shareURL(s.Code), Kind: s.Kind,
		FeedURL: nullable(s.FeedURL), EpisodeGUID: nullable(s.EpisodeGUID), PodcastGUID: nullable(s.PodcastGUID),
		StationID: nullable(s.StationID), Title: s.Title, PodcastTitle: nullable(s.PodcastTitle),
		ImageURL: nullable(s.ImageURL), Description: nullable(s.Description),
	}
}

// createShareRequest is the CreateShareRequest schema. Pointers tell an absent
// or null field from an empty one.
type createShareRequest struct {
	Kind         string  `json:"kind"`
	FeedURL      *string `json:"feedUrl"`
	EpisodeGUID  *string `json:"episodeGuid"`
	PodcastGUID  *string `json:"podcastGuid"`
	StationID    *string `json:"stationId"`
	Title        *string `json:"title"`
	PodcastTitle *string `json:"podcastTitle"`
	ImageURL     *string `json:"imageUrl"`
	Description  *string `json:"description"`
	// DurationSeconds is a pointer to a float64 so that 1.5 and 1e12 are told
	// from a whole number instead of being cut by the decoder.
	DurationSeconds *float64 `json:"durationSeconds"`
}

type shares struct {
	cfg    config
	create *rateLimiter
	read   *rateLimiter
}

func registerShareRoutes(mux *http.ServeMux, cfg config) {
	h := &shares{
		cfg:    cfg,
		create: newRateLimiter(cfg.shareLimits.Create, cfg.shareLimits.CreateWindow, cfg.now),
		read:   newRateLimiter(cfg.rateLimit, cfg.rateWindow, cfg.now),
	}
	mux.HandleFunc("POST /v1/shares", h.createShare)
	mux.HandleFunc("GET /v1/shares/{code}", h.getShare)
}

// ready answers 503 when there is no store or no share host: a server state,
// checked before the client's rate budget is spent.
func (h *shares) ready(w http.ResponseWriter) bool {
	if h.cfg.shares == nil || h.cfg.shareHost == "" {
		writeError(w, http.StatusServiceUnavailable, "shares_unavailable", "share links are not available on this server")
		return false
	}
	return true
}

// internal answers a fixed 500. Only the operation is logged: driver errors
// can embed hosts or values, and the request holds feed URLs.
func (h *shares) internal(w http.ResponseWriter, r *http.Request, op string) {
	if r.Context().Err() != nil {
		return // the client went away
	}
	h.cfg.stats.StoreError(op)
	h.cfg.logger.Error("store operation failed", "op", op)
	writeError(w, http.StatusInternalServerError, "internal_error", "internal error")
}

func (h *shares) createShare(w http.ResponseWriter, r *http.Request) {
	if !h.ready(w) {
		return
	}
	if ok, retry := h.create.allow(clientIP(r, h.cfg.trustCFIP)); !ok {
		writeRetry(w, retry)
		return
	}
	var req createShareRequest
	if !decodeStrictBody(w, r, &req, maxShareBody) {
		return
	}
	s, msg := validateShare(req)
	if msg != "" {
		badRequest(w, msg)
		return
	}
	// On the validated, trimmed feed URL that would be stored (radio has none).
	if s.FeedURL != "" && refusePrivateFeed(w, s.FeedURL) {
		return
	}
	// An episode whose GUID embeds credentials (a feed without GUIDs uses the
	// audio URL) comes from a private feed too; the GUID is never echoed.
	if s.Kind == "episode" && guidHasUserInfo(s.EpisodeGUID) {
		writeError(w, http.StatusBadRequest, "private_feed", "private feeds are never shared or submitted")
		return
	}
	now := h.cfg.now() // one instant for the store, Retry-After and the alert
	// A collision with another item's code is astronomically unlikely, but a
	// new code is cheap; the same item always gets its stored code back.
	for range maxShareCodeTries {
		code, err := newShareCode()
		if err != nil {
			h.internal(w, r, "share code")
			return
		}
		s.Code = code
		stored, created, err := h.cfg.shares.UpsertShareCapped(r.Context(), s, now)
		if errors.Is(err, store.ErrCodeTaken) {
			continue
		}
		if errors.Is(err, store.ErrShareCapReached) {
			h.capReached(w, now)
			return
		}
		if err != nil {
			h.internal(w, r, "upsert share")
			return
		}
		status := http.StatusOK
		if created {
			status = http.StatusCreated
			h.cfg.stats.ShareCreated()
		}
		writeNoStore(w, status, toShareJSON(h.cfg, stored))
		return
	}
	h.internal(w, r, "share code taken")
}

// capReached answers a creation the global daily cap refused (S5 of
// odd/tasks/launch-fixes.md): 429 with its own code, so an app can tell it from
// the per-client rate limit, and Retry-After the seconds to the next UTC
// midnight, when the count starts again. The counter feeds the daily report;
// the alert mail is sent by the store the server is built with (see main), not
// here. now is the instant the store evaluated the request at.
func (h *shares) capReached(w http.ResponseWriter, now time.Time) {
	h.cfg.stats.ShareRefused()
	now = now.UTC()
	next := store.ShareDay(now).AddDate(0, 0, 1)
	secs := int((next.Sub(now) + time.Second - 1) / time.Second)
	w.Header().Set("Retry-After", strconv.Itoa(max(secs, 1)))
	w.Header().Set("Cache-Control", "no-store")
	writeError(w, http.StatusTooManyRequests, "share_cap_reached", "too many new share links were created today; try again after midnight UTC")
}

func (h *shares) getShare(w http.ResponseWriter, r *http.Request) {
	if !h.ready(w) {
		return
	}
	if ok, retry := h.read.allow(clientIP(r, h.cfg.trustCFIP)); !ok {
		writeRetry(w, retry)
		return
	}
	code := r.PathValue("code")
	if !shareCode.MatchString(code) {
		writeError(w, http.StatusNotFound, "not_found", "unknown share link")
		return
	}
	s, err := h.cfg.shares.GetShare(r.Context(), code)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusNotFound, "not_found", "unknown share link")
		return
	}
	if errors.Is(err, store.ErrShareGone) {
		writeNoStore(w, http.StatusGone, errorBody{Error: errorDetail{Code: "share_removed", Message: "this share link was removed"}})
		return
	}
	if err != nil {
		h.internal(w, r, "get share")
		return
	}
	writeNoStore(w, http.StatusOK, toShareJSON(h.cfg, s))
}

// newShareCode is shareCodeLen random characters of shareCodeAlphabet. Bytes
// of 248 or more are skipped so every character is equally likely.
func newShareCode() (string, error) {
	out := make([]byte, 0, shareCodeLen)
	buf := make([]byte, 2*shareCodeLen)
	limit := byte(256 - 256%len(shareCodeAlphabet))
	for len(out) < shareCodeLen {
		if _, err := rand.Read(buf); err != nil {
			return "", err
		}
		for _, b := range buf {
			if b < limit && len(out) < shareCodeLen {
				out = append(out, shareCodeAlphabet[int(b)%len(shareCodeAlphabet)])
			}
		}
	}
	return string(out), nil
}

// validateShare checks a request against the rules of its kind and returns
// the record to store (without code), or the message of the first problem. A
// message names a field, never its value.
func validateShare(req createShareRequest) (store.Share, string) {
	val := func(p *string) string {
		if p == nil {
			return ""
		}
		return strings.TrimSpace(*p)
	}
	s := store.Share{Kind: req.Kind}
	if !slices.Contains(store.ShareKinds, req.Kind) {
		return s, "kind must be episode, podcast or radio"
	}
	// Fields that belong to another kind are refused rather than ignored: the
	// app that sends them has the wrong idea of the item.
	if req.Kind != "episode" && req.DurationSeconds != nil {
		return s, "durationSeconds does not apply to a " + req.Kind
	}
	absent := func(name string, p *string) string {
		if val(p) != "" {
			return name + " does not apply to a " + req.Kind
		}
		return ""
	}
	s.Title = val(req.Title)
	s.PodcastTitle = val(req.PodcastTitle)
	s.Description = strings.TrimSpace(derefOr(req.Description))
	s.ImageURL = val(req.ImageURL)
	s.FeedURL, s.EpisodeGUID, s.PodcastGUID, s.StationID = val(req.FeedURL), val(req.EpisodeGUID), val(req.PodcastGUID), val(req.StationID)

	var msg string
	switch req.Kind {
	case "episode":
		msg = firstMessage(absent("podcastGuid", req.PodcastGUID), absent("stationId", req.StationID))
		if msg == "" && !validShareURL(s.FeedURL) {
			msg = "feedUrl must be an http or https URL without credentials"
		}
		if msg == "" && !validGUID(s.EpisodeGUID) {
			msg = "episodeGuid must be 1 to 1024 bytes"
		}
		if msg == "" && req.DurationSeconds != nil {
			d := *req.DurationSeconds
			if d < 1 || d > maxShareDuration || d != float64(int(d)) {
				msg = "durationSeconds must be a whole number from 1 to 172800"
			}
			s.DurationSeconds = int(d)
		}
	case "podcast":
		msg = firstMessage(absent("episodeGuid", req.EpisodeGUID), absent("podcastTitle", req.PodcastTitle), absent("stationId", req.StationID))
		if msg == "" && !validShareURL(s.FeedURL) {
			msg = "feedUrl must be an http or https URL without credentials"
		}
		if msg == "" && s.PodcastGUID != "" && (!validGUID(s.PodcastGUID) || len(s.PodcastGUID) > maxGUIDRunes) {
			msg = "podcastGuid must be at most 200 bytes"
		}
	case "radio":
		msg = firstMessage(absent("feedUrl", req.FeedURL), absent("episodeGuid", req.EpisodeGUID), absent("podcastGuid", req.PodcastGUID), absent("podcastTitle", req.PodcastTitle))
		if msg == "" && !validShareStation(s.StationID) {
			msg = "stationId must be a lower-case stationuuid or curated:<slug>"
		}
	}
	switch {
	case msg != "":
		return s, msg
	case s.Title == "" || !plainText(s.Title, maxShareTitleRunes, false):
		return s, "title must be 1 to 200 characters of plain text"
	case !plainText(s.PodcastTitle, maxShareTitleRunes, false):
		return s, "podcastTitle must be at most 200 characters of plain text"
	case !plainText(s.Description, maxShareDescRunes, true):
		return s, "description must be at most 300 characters of plain text"
	case s.ImageURL != "" && !validShareURL(s.ImageURL):
		return s, "imageUrl must be an http or https URL without credentials"
	}
	return s, ""
}

func validShareStation(id string) bool {
	return len(id) <= maxShareStationID && (radioUUID.MatchString(id) || radioCurated.MatchString(id))
}

// plainText reports whether s is valid UTF-8 of at most max characters with no
// control character (newlines and tabs only when allowed): what an HTML page
// shows as is, after escaping.
func plainText(s string, max int, multiline bool) bool {
	if !utf8.ValidString(s) || utf8.RuneCountInString(s) > max {
		return false
	}
	for _, r := range s {
		if unicode.IsControl(r) && !(multiline && (r == '\n' || r == '\r' || r == '\t')) {
			return false
		}
	}
	return true
}

func derefOr(p *string) string {
	if p == nil {
		return ""
	}
	return *p
}

func firstMessage(msgs ...string) string {
	for _, m := range msgs {
		if m != "" {
			return m
		}
	}
	return ""
}

// shareFields are the exact (case-sensitive) names of createShareRequest.
var shareFields = map[string]bool{
	"kind": true, "feedUrl": true, "episodeGuid": true, "podcastGuid": true, "stationId": true,
	"title": true, "podcastTitle": true, "imageUrl": true, "description": true, "durationSeconds": true,
}

// decodeStrictBody is decodeBodyLimit that also refuses a field the schema does
// not have: an app that sends one (a user id, say) has the wrong idea of what
// is stored, and nothing may be written on that basis. The names are compared
// exactly: encoding/json would accept "feedURL" for "feedUrl" even with
// DisallowUnknownFields. Used by the share endpoint only; the other endpoints
// keep ignoring unknown fields.
func decodeStrictBody(w http.ResponseWriter, r *http.Request, v any, limit int64) bool {
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	if err != nil {
		badRequest(w, "body must be a JSON object")
		return false
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	var fields map[string]json.RawMessage
	if err := dec.Decode(&fields); err != nil || fields == nil {
		badRequest(w, "body must be a JSON object")
		return false
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		badRequest(w, "body must be a single JSON object")
		return false
	}
	// Decoding into a map keeps the last of a repeated name and drops the
	// others: a body that says "durationSeconds" twice is refused instead.
	if hasDuplicateKey(raw) {
		badRequest(w, "body has a field name that is repeated")
		return false
	}
	for name := range fields {
		if !shareFields[name] {
			badRequest(w, "body has a field that is not in the documented schema")
			return false
		}
	}
	if err := json.Unmarshal(raw, v); err != nil {
		badRequest(w, "a field has the wrong type")
		return false
	}
	return true
}

// hasDuplicateKey reports whether the top-level object of raw (already known
// to be one valid JSON object) names a field twice. Names are compared after
// unescaping, so "title" and "tit\u006ce" are the same name.
func hasDuplicateKey(raw []byte) bool {
	dec := json.NewDecoder(bytes.NewReader(raw))
	if _, err := dec.Token(); err != nil { // the opening brace
		return false
	}
	seen := map[string]bool{}
	for dec.More() {
		tok, err := dec.Token()
		name, ok := tok.(string)
		if err != nil || !ok {
			return false
		}
		if seen[name] {
			return true
		}
		seen[name] = true
		var skip json.RawMessage
		if err := dec.Decode(&skip); err != nil {
			return false
		}
	}
	return false
}

// validShareURL is validSubmitURL (http or https, no userinfo, no secret-looking
// query parameter) plus: the host is public. A share record is shown on a public
// page and its cover is fetched by the server, so a name or address that only
// means something inside a network (localhost, a single-label name, .local,
// private, loopback, link-local or shared addresses) is refused.
func validShareURL(s string) bool {
	if !validSubmitURL(s) {
		return false
	}
	u, err := url.Parse(s)
	if err != nil {
		return false
	}
	host := strings.ToLower(strings.TrimSuffix(u.Hostname(), "."))
	if ip, err := netip.ParseAddr(host); err == nil {
		return publicAddr(ip)
	}
	return publicHostName(host)
}

var (
	hostLabel   = regexp.MustCompile(`^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$`)
	hostTLD     = regexp.MustCompile(`^([a-z]{2,63}|xn--[a-z0-9-]{1,59})$`)
	privateTLDs = map[string]bool{"local": true, "localhost": true, "internal": true, "lan": true, "home": true, "corp": true, "intranet": true, "invalid": true, "arpa": true}
)

// publicHostName reports whether host looks like a name of the public DNS: at
// least two labels, letters, digits and hyphens, a top-level label of letters
// (so 127.1 or 0x7f.0.0.1 are not names) that is not reserved for private use.
func publicHostName(host string) bool {
	if len(host) > 253 {
		return false
	}
	labels := strings.Split(host, ".")
	if len(labels) < 2 {
		return false
	}
	for _, l := range labels {
		if !hostLabel.MatchString(l) {
			return false
		}
	}
	tld := labels[len(labels)-1]
	return hostTLD.MatchString(tld) && !privateTLDs[tld]
}
