package admin

import (
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"strings"
)

// Settings is the configuration the backoffice needs from the environment.
type Settings struct {
	Host       string   // BLACKHOLECAST_ADMIN_HOST: the only host that reaches the backoffice
	TeamDomain string   // BLACKHOLECAST_ADMIN_TEAM_DOMAIN: https://<team>.cloudflareaccess.com
	Audience   string   // BLACKHOLECAST_ADMIN_AUD: the Access application's AUD tag
	Emails     []string // BLACKHOLECAST_ADMIN_EMAILS (optional): comma-separated allowlist
}

// SettingsFromEnv reads the settings. The backoffice is off (false) unless the
// host, the team domain and the AUD tag are all set and valid; when some but
// not all are set, or one is invalid, it logs which variable and never a value.
// Nothing set: off, silently.
func SettingsFromEnv(getenv func(string) string) (Settings, bool) {
	raw := Settings{
		Host:       strings.TrimSpace(getenv("BLACKHOLECAST_ADMIN_HOST")),
		TeamDomain: strings.TrimSpace(getenv("BLACKHOLECAST_ADMIN_TEAM_DOMAIN")),
		Audience:   strings.TrimSpace(getenv("BLACKHOLECAST_ADMIN_AUD")),
	}
	emails := getenv("BLACKHOLECAST_ADMIN_EMAILS")
	if raw.Host == "" && raw.TeamDomain == "" && raw.Audience == "" && strings.TrimSpace(emails) == "" {
		return Settings{}, false
	}
	var missing []string
	for _, v := range []struct{ name, val string }{
		{"BLACKHOLECAST_ADMIN_HOST", raw.Host},
		{"BLACKHOLECAST_ADMIN_TEAM_DOMAIN", raw.TeamDomain},
		{"BLACKHOLECAST_ADMIN_AUD", raw.Audience},
	} {
		if v.val == "" {
			missing = append(missing, v.name)
		}
	}
	if len(missing) > 0 {
		slog.Warn("backoffice disabled: these variables must all be set: " + strings.Join(missing, ", "))
		return Settings{}, false
	}
	if strings.ContainsAny(raw.Host, "/:@ ") {
		slog.Warn("backoffice disabled: BLACKHOLECAST_ADMIN_HOST must be a bare host name")
		return Settings{}, false
	}
	team := strings.TrimRight(raw.TeamDomain, "/")
	u, err := url.Parse(team)
	if err != nil || u.Scheme != "https" || u.User != nil || u.Path != "" || u.RawQuery != "" || u.Fragment != "" || u.Port() != "" ||
		!strings.HasSuffix(u.Hostname(), ".cloudflareaccess.com") || len(u.Hostname()) == len(".cloudflareaccess.com") {
		slog.Warn("backoffice disabled: BLACKHOLECAST_ADMIN_TEAM_DOMAIN must look like https://<team>.cloudflareaccess.com")
		return Settings{}, false
	}
	out := Settings{Host: normalizeHost(raw.Host), TeamDomain: team, Audience: raw.Audience}
	for _, e := range strings.Split(emails, ",") {
		if e = strings.TrimSpace(e); e != "" {
			out.Emails = append(out.Emails, e)
		}
	}
	return out, true
}

// normalizeHost lower-cases a Host header or configured host and drops the
// port and a trailing dot, so "ADMIN.example.com.:443" is "admin.example.com".
func normalizeHost(h string) string {
	h = strings.ToLower(strings.TrimSpace(h))
	if host, _, err := net.SplitHostPort(h); err == nil {
		h = host
	}
	return strings.TrimSuffix(h, ".")
}

// HostRouter sends requests for host to adminH and every other host to apiH,
// so the API never sees the admin host and the backoffice never sees any
// other.
func HostRouter(host string, adminH, apiH http.Handler) http.Handler {
	want := normalizeHost(host)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if normalizeHost(r.Host) == want {
			adminH.ServeHTTP(w, r)
			return
		}
		apiH.ServeHTTP(w, r)
	})
}
