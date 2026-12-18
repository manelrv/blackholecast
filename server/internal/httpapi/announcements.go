package httpapi

import (
	"context"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"blackholecast/server/internal/store"
)

// WithAnnouncements enables GET /v1/announcements, reading the announcements
// the backoffice publishes. Without it the route answers 503
// announcements_unavailable.
func WithAnnouncements(s store.AnnouncementStore) Option {
	return func(c *config) { c.announcements = s }
}

// announcementsCacheTTL is how long an answer is kept, so app opens do not
// each read the database; a published or deleted announcement shows within
// about this time.
const announcementsCacheTTL = time.Minute

// maxAnnouncementBuild is the largest build number accepted (a Postgres
// integer).
const maxAnnouncementBuild = 1<<31 - 1

// announcementJSON is the Announcement schema of the API: what the app needs
// to show it. Who it is for (platforms, builds, languages) stays on the
// server.
type announcementJSON struct {
	ID       string    `json:"id"`
	Kind     string    `json:"kind"`
	Critical bool      `json:"critical"`
	Title    string    `json:"title"`
	Body     string    `json:"body"`
	Link     *string   `json:"link"`
	StartsAt time.Time `json:"startsAt"`
	EndsAt   time.Time `json:"endsAt"`
}

type announcementsResponse struct {
	Announcements []announcementJSON `json:"announcements"`
}

type announcementsHandler struct {
	cfg   config
	limit *rateLimiter
	cache *flightCache[[]announcementJSON]
}

func registerAnnouncementRoutes(mux *http.ServeMux, cfg config) {
	h := &announcementsHandler{
		cfg:   cfg,
		limit: newRateLimiter(cfg.rateLimit, cfg.rateWindow, cfg.now),
		cache: newFlightCache[[]announcementJSON]("announcements", cfg.cacheSize, cfg.now, newLabeledFetchGuard(cfg, "announcements")),
	}
	mux.HandleFunc("GET /v1/announcements", limitedQuery(cfg, h.limit, h.serve))
}

func (h *announcementsHandler) serve(w http.ResponseWriter, r *http.Request, query url.Values) {
	if !single(query, "platform", "build", "lang") {
		badRequest(w, "repeated query parameters")
		return
	}
	var q store.AnnouncementQuery
	if query.Has("platform") {
		q.Platform = strings.ToLower(strings.TrimSpace(query.Get("platform")))
		if !validPlatform(q.Platform) {
			badRequest(w, "platform must be one of ios, android, macos, windows, linux")
			return
		}
	}
	if query.Has("build") {
		n, err := strconv.Atoi(query.Get("build"))
		if err != nil || n < 1 || n > maxAnnouncementBuild {
			badRequest(w, "build must be an integer between 1 and 2147483647")
			return
		}
		q.Build = n
	}
	if query.Has("lang") {
		q.Lang = strings.ToLower(strings.TrimSpace(query.Get("lang")))
		if q.Lang != "" && !homeLang.MatchString(q.Lang) {
			badRequest(w, "lang must be one language code of 2 or 3 letters")
			return
		}
	}
	if h.cfg.announcements == nil {
		writeError(w, http.StatusServiceUnavailable, "announcements_unavailable", "announcements are not available on this server")
		return
	}
	key := q.Platform + "\x00" + strconv.Itoa(q.Build) + "\x00" + q.Lang
	v, stale, err := h.cache.do(r.Context(), key, func(ctx context.Context) ([]announcementJSON, time.Duration, error) {
		list, err := h.cfg.announcements.ListCurrentAnnouncements(ctx, h.cfg.now(), q)
		if err != nil {
			return nil, 0, err
		}
		out := make([]announcementJSON, 0, len(list))
		for _, a := range list {
			t := a.Texts.For(q.Lang)
			out = append(out, announcementJSON{
				ID: a.ID, Kind: a.Kind, Critical: a.Critical, Title: t.Title, Body: t.Body, Link: a.Link,
				StartsAt: a.StartsAt, EndsAt: a.EndsAt,
			})
		}
		return out, announcementsCacheTTL, nil
	})
	if err != nil {
		if r.Context().Err() != nil {
			return // the client went away
		}
		writeError(w, http.StatusServiceUnavailable, "announcements_unavailable", "announcements could not be read")
		return
	}
	if stale {
		w.Header().Set("X-Cache", "stale")
	}
	writeJSON(w, http.StatusOK, announcementsResponse{Announcements: v})
}
