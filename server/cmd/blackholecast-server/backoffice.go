package main

import (
	"log/slog"
	"net/http"

	"blackholecast/server/internal/access"
	"blackholecast/server/internal/admin"
	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
)

// withBackoffice puts the backoffice (announcements, minimum app build, share takedown and cap, login email cap) on its own host in front of
// api: the admin host reaches only the backoffice and every other host only
// the API. It returns api unchanged (the backoffice is off) unless the
// BLACKHOLECAST_ADMIN_HOST, _TEAM_DOMAIN and _AUD variables are set and valid
// and the database is there. A backoffice that cannot start never stops the
// API (S6 of odd/tasks/announcements.md).
func withBackoffice(getenv func(string) string, api http.Handler, as store.AnnouncementStore, inv *httpapi.AnnouncementsInvalidator,
	mb store.MinBuildStore, minInv *httpapi.MinBuildInvalidator, sh store.ShareStore, lm store.LoginMailStore) http.Handler {
	cfg, ok := admin.SettingsFromEnv(getenv)
	if !ok {
		return api
	}
	if as == nil {
		slog.Warn("backoffice disabled: DATABASE_URL is not set")
		return api
	}
	v, err := access.NewVerifier(access.Config{TeamDomain: cfg.TeamDomain, Audience: cfg.Audience, Emails: cfg.Emails})
	if err != nil {
		slog.Warn("backoffice disabled: the Access verifier could not start")
		return api
	}
	h, err := admin.New(admin.Config{Host: cfg.Host, Verifier: v, Store: as, Invalidate: inv.Invalidate,
		MinBuilds: mb, InvalidateMinBuilds: minInv.Invalidate, Shares: sh, LoginMail: lm})
	if err != nil {
		slog.Warn("backoffice disabled: it could not start")
		return api
	}
	slog.Info("backoffice enabled")
	return admin.HostRouter(cfg.Host, h, api)
}
