package main

import (
	"log/slog"
	"net/http"
	"strings"

	"blackholecast/server/internal/admin"
	"blackholecast/server/internal/httpapi"
)

// defaultAppID is the bundle id (iOS) and package name (Android) of the
// store apps.
const defaultAppID = "com.blackholecast.app"

// shareSettings reads the share link settings (D55, S3 and S6 of
// odd/tasks/share-links.md) and returns the share host ("" when off) and the
// options both the API and the share host handler take.
//
//   - BLACKHOLECAST_SHARE_HOST: the bare host name the links are on, for
//     example share.blackholecast.com. The server tells the share host from
//     the API host by the Host header, like the backoffice's host (see
//     withShareHost). Unset: share links are off and POST /v1/shares answers
//     503 shares_unavailable.
//   - BLACKHOLECAST_SHARE_APPLE_TEAM_ID (and optionally
//     BLACKHOLECAST_SHARE_APPLE_BUNDLE_ID, default com.blackholecast.app)
//     enable /.well-known/apple-app-site-association.
//   - BLACKHOLECAST_SHARE_ANDROID_SHA256, comma-separated SHA-256 fingerprints
//     of the signing certificates (upload key and Play App Signing key), and
//     optionally BLACKHOLECAST_SHARE_ANDROID_PACKAGE (default
//     com.blackholecast.app), enable /.well-known/assetlinks.json.
//
// A file whose settings are not set answers 404. An invalid setting is
// ignored with a warning that names the variable, never its value.
func shareSettings(getenv func(string) string) (host string, opts []httpapi.Option) {
	get := func(name string) string { return strings.TrimSpace(getenv(name)) }
	host = get("BLACKHOLECAST_SHARE_HOST")
	switch {
	case host == "":
		slog.Warn("share links disabled: BLACKHOLECAST_SHARE_HOST is not set, POST /v1/shares answers 503")
	case strings.ContainsAny(host, "/:@ \t"):
		slog.Warn("share links disabled: BLACKHOLECAST_SHARE_HOST must be a bare host name")
		host = ""
	default:
		opts = append(opts, httpapi.WithShareHost(host))
	}
	if team := get("BLACKHOLECAST_SHARE_APPLE_TEAM_ID"); team != "" {
		bundle := get("BLACKHOLECAST_SHARE_APPLE_BUNDLE_ID")
		if bundle == "" {
			bundle = defaultAppID
		}
		if opt, err := httpapi.WithAppleApp(team, bundle); err != nil {
			slog.Warn("apple-app-site-association disabled: BLACKHOLECAST_SHARE_APPLE_TEAM_ID or BLACKHOLECAST_SHARE_APPLE_BUNDLE_ID is not valid")
		} else {
			opts = append(opts, opt)
		}
	}
	if raw := get("BLACKHOLECAST_SHARE_ANDROID_SHA256"); raw != "" {
		pkg := get("BLACKHOLECAST_SHARE_ANDROID_PACKAGE")
		if pkg == "" {
			pkg = defaultAppID
		}
		var prints []string
		for _, f := range strings.Split(raw, ",") {
			if f = strings.TrimSpace(f); f != "" {
				prints = append(prints, f)
			}
		}
		if opt, err := httpapi.WithAndroidApp(pkg, prints); err != nil {
			slog.Warn("assetlinks.json disabled: BLACKHOLECAST_SHARE_ANDROID_SHA256 or BLACKHOLECAST_SHARE_ANDROID_PACKAGE is not valid")
		} else {
			opts = append(opts, opt)
		}
	}
	return host, opts
}

// newShareHandler builds the handler of the share host: the same options as
// the API (the store, the host, the app files), and the same client IP rule
// for the rate limits.
func newShareHandler(getenv func(string) string, extra ...httpapi.Option) http.Handler {
	opts := []httpapi.Option{httpapi.WithTrustCFConnectingIP(getenv("BLACKHOLECAST_TRUST_CF_CONNECTING_IP") == "true")}
	return httpapi.NewShareHandler(append(opts, extra...)...)
}

// withShareHost puts the share pages on their own host in front of api: the
// share host reaches only the share pages (never /v1/* or /health), and every
// other host only the API (never a share page). Only the Host header decides:
// the same rule as the backoffice (admin.HostRouter), because a second
// listener would need its own port, tunnel route and health check, while the
// Cloudflare Tunnel already keeps the original Host of every hostname it
// forwards to the one origin port. X-Forwarded-Host and Forwarded are never
// read. With no host it returns api unchanged.
func withShareHost(host string, api, site http.Handler) http.Handler {
	if host == "" {
		return api
	}
	slog.Info("share links enabled")
	return admin.HostRouter(host, site, api)
}
