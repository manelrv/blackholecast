package httpapi

import (
	"context"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"blackholecast/server/internal/store"
)

// WithAnnouncements enables GET /v1/announcements, reading the announcements
// the backoffice publishes. Without it the route answers 503
// announcements_unavailable.
func WithAnnouncements(s store.AnnouncementStore) Option {
	return func(c *config) { c.announcements = s }
}

// AnnouncementsInvalidator lets the backoffice drop the announcements cache of
// this process after a write, so the change shows at once. Other replicas keep
// their entry until its 1-minute TTL ends. The zero value is ready; pass it
// with WithAnnouncementsInvalidator and call Invalidate from the writer.
type AnnouncementsInvalidator struct {
	mu sync.Mutex
	fn func()
}

// Invalidate drops the cached answers; it does nothing before the handler
// exists.
func (i *AnnouncementsInvalidator) Invalidate() {
	i.mu.Lock()
	fn := i.fn
	i.mu.Unlock()
	if fn != nil {
		fn()
	}
}

// WithAnnouncementsInvalidator connects inv to the announcements cache.
func WithAnnouncementsInvalidator(inv *AnnouncementsInvalidator) Option {
	return func(c *config) { c.announcementsInv = inv }
}

// announcementsCacheTTL is how long an answer is kept, so app opens do not
// each read the database; a published or deleted announcement shows within
// about this time.
const announcementsCacheTTL = time.Minute

// announcementsStaleCap is how long past its fresh TTL a cached snapshot may
// still be served, and only when the store cannot be read (with a healthy store
// an expired entry is refreshed before answering). Past it the answer is 503:
// the app ignores failures silently (S6), which is better than a notice that
// may have ended or been deleted.
const announcementsStaleCap = 3 * time.Minute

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

// announcementsSnapshot is what the cache keeps: the current announcements
// when they were read, and that time.
type announcementsSnapshot struct {
	list []announcementJSON
	at   time.Time
}

type announcementsHandler struct {
	cfg   config
	limit *rateLimiter
	cache *flightCache[announcementsSnapshot]
}

func registerAnnouncementRoutes(mux *http.ServeMux, cfg config) {
	h := &announcementsHandler{
		cfg:   cfg,
		limit: newRateLimiter(cfg.rateLimit, cfg.rateWindow, cfg.now),
		cache: newFlightCache[announcementsSnapshot]("announcements", cfg.cacheSize, cfg.now, newLabeledFetchGuard(cfg, "announcements")),
	}
	if inv := cfg.announcementsInv; inv != nil {
		inv.mu.Lock()
		inv.fn = h.cache.clear
		inv.mu.Unlock()
	}
	h.cache.blockingStale = announcementsStaleCap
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
	v, stale, err := h.cache.do(r.Context(), key, func(ctx context.Context) (announcementsSnapshot, time.Duration, error) {
		list, err := h.cfg.announcements.ListCurrentAnnouncements(ctx, h.cfg.now(), q)
		if err != nil {
			return announcementsSnapshot{}, 0, err
		}
		out := make([]announcementJSON, 0, len(list))
		for _, a := range list {
			t := a.Texts.For(q.Lang)
			out = append(out, announcementJSON{
				ID: a.ID, Kind: a.Kind, Critical: a.Critical, Title: t.Title, Body: t.Body, Link: a.Link,
				StartsAt: a.StartsAt, EndsAt: a.EndsAt,
			})
		}
		return announcementsSnapshot{list: out, at: h.cfg.now()}, announcementsCacheTTL, nil
	})
	if err != nil {
		if r.Context().Err() != nil {
			return // the client went away
		}
		writeError(w, http.StatusServiceUnavailable, "announcements_unavailable", "announcements could not be read")
		return
	}
	now := h.cfg.now()
	if stale {
		if now.Sub(v.at) > announcementsCacheTTL+announcementsStaleCap {
			writeError(w, http.StatusServiceUnavailable, "announcements_unavailable", "announcements could not be read")
			return
		}
		w.Header().Set("X-Cache", "stale")
	}
	writeJSON(w, http.StatusOK, announcementsResponse{Announcements: stillCurrent(v.list, now, stale)})
}

// stillCurrent is the cached list as it is at now: an announcement that has not
// started or has ended is left out even on a fresh hit, so none outlives its
// window. A stale snapshot (the store could not be read) also loses its
// critical announcements: they are the ones that must not show after they were
// withdrawn. A deletion shows within the cache TTL. Never nil.
func stillCurrent(list []announcementJSON, now time.Time, stale bool) []announcementJSON {
	out := make([]announcementJSON, 0, len(list))
	for _, a := range list {
		if now.Before(a.StartsAt) || !now.Before(a.EndsAt) || (stale && a.Critical) {
			continue
		}
		out = append(out, a)
	}
	return out
}
