package errsummary

import (
	"path"
	"regexp"
	"strings"
	"time"
)

// Submission outcomes of POST /v1/podcasts/submit, the only values
// Counters.Submission accepts: a valid request received, a feed newly sent to
// Podcast Index, and a request answered with a refusal (allowance, upstream
// failure or a full table).
const (
	Submitted = "submitted"
	Added     = "added"
	Refused   = "refused"
)

var submissionKinds = []string{Submitted, Added, Refused}

// usageKeys are the request groups counted on their own, in report order.
var usageKeys = []string{"search", "discover.home", "discover.trending", "discover.categories", "discover.newshows",
	"discover.byperson", "discover.byguid", "radio.search", "radio.station"}

// usageOf names the counted request group of a route pattern ("" when it is
// none). Only a request that matched one of these routes counts: the pattern
// is the mux's, so an unmatched path under the same prefix never does.
func usageOf(pattern string) string {
	if i := strings.LastIndex(pattern, " "); i >= 0 {
		pattern = pattern[i+1:] // drop the method
	}
	switch pattern {
	case "/v1/search/podcasts":
		return "search"
	case "/v1/discover/home":
		return "discover.home"
	case "/v1/discover/trending":
		return "discover.trending"
	case "/v1/discover/categories":
		return "discover.categories"
	case "/v1/discover/newshows":
		return "discover.newshows"
	case "/v1/discover/byperson":
		return "discover.byperson"
	case "/v1/podcasts/byguid":
		return "discover.byguid"
	case "/v1/radio/search":
		return "radio.search"
	case "/v1/radio/stations/{id}":
		return "radio.station"
	}
	return ""
}

// latencyGroups are the endpoint groups of the response time table, in report
// order. "other" is everything else.
var latencyGroups = []string{"accounts/sync", "discover", "search", "shares", "radio", "other"}

func latencyGroupOf(p string) string {
	p = path.Clean("/" + p)
	for _, g := range []struct{ prefix, name string }{
		{"/v1/auth", "accounts/sync"},
		{"/v1/account", "accounts/sync"},
		{"/v1/sync", "accounts/sync"},
		{"/v1/transcripts", "accounts/sync"},
		{"/v1/podcasts/submit", "accounts/sync"},
		{"/v1/discover", "discover"},
		{"/v1/podcasts/byguid", "discover"},
		{"/v1/search", "search"},
		{"/v1/shares", "shares"},
		{"/v1/radio", "radio"},
	} {
		if p == g.prefix || strings.HasPrefix(p, g.prefix+"/") {
			return g.name
		}
	}
	return "other"
}

// bucketsMS are the upper bounds, in milliseconds, of the response time
// histogram; one more slot counts what is slower than the last bound.
var bucketsMS = [...]int{5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000}

// Histogram counts response times in fixed buckets: its size never grows.
type Histogram [len(bucketsMS) + 1]int

func (h *Histogram) observe(d time.Duration) {
	i := 0
	for i < len(bucketsMS) && d > time.Duration(bucketsMS[i])*time.Millisecond {
		i++
	}
	h[i]++
}

func (h *Histogram) add(o Histogram) {
	for i, v := range o {
		h[i] += v
	}
}

// Count is the number of observations.
func (h Histogram) Count() int {
	n := 0
	for _, v := range h {
		n += v
	}
	return n
}

// P95 is the upper bound, in milliseconds, of the bucket holding the 95th
// percentile; over is true when that is beyond the last bound (ms is then 0).
// An empty histogram gives 0, false.
func (h Histogram) P95() (ms int, over bool) {
	n := h.Count()
	if n == 0 {
		return 0, false
	}
	rank := (n*95 + 99) / 100 // ceil(0.95 n)
	cum := 0
	for i, v := range h {
		cum += v
		if cum >= rank {
			if i == len(bucketsMS) {
				return 0, true
			}
			return bucketsMS[i], false
		}
	}
	return 0, true
}

// Reading is a number read from the store at send time. The zero value means
// the read was not possible or failed ("unavailable").
type Reading struct {
	Value int64
	OK    bool
}

// Shared is a share link created in the window, as the store knows it.
type Shared struct {
	Kind         string
	Title        string
	PodcastTitle string
	Code         string
}

// SharedItem is a Shared ready for the report: the share URL is built.
type SharedItem struct {
	Kind         string
	Title        string
	PodcastTitle string
	URL          string
}

// maxTitleRunes bounds a title in the report line.
const maxTitleRunes = 100

var (
	emailLike = regexp.MustCompile(`[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+`)
	// No \b: it treats "_" as a word character, so "_192.0.2.31_" would
	// slip through. A digit run in a longer number is masked too (defence in
	// depth, titles are public text).
	ipv4Like = regexp.MustCompile(`\d{1,3}(?:\.\d{1,3}){3}`)
	// An IPv6 address that ends in an embedded IPv4 one (::ffff:192.0.2.31)
	// is replaced whole before the plain IPv6 and IPv4 patterns run.
	ipv6v4Like = regexp.MustCompile(`(?i)(?:[0-9a-f]{0,4}:){2,6}\d{1,3}(?:\.\d{1,3}){3}`)
	ipv6Like   = regexp.MustCompile(`(?i)(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}|(?:[0-9a-f]{1,4}:){1,7}:(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?|::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})`)
)

// title cleans a public title for the report: control characters dropped,
// email-like and IP-like text replaced by "[email]" and "[ip]", trimmed and
// cut to max runes. Only titles go through it, never a URL.
func title(s string, max int) string {
	s = strings.Map(noControl, s)
	s = emailLike.ReplaceAllString(s, "[email]")
	s = ipv6v4Like.ReplaceAllString(s, "[ip]")
	s = ipv4Like.ReplaceAllString(s, "[ip]")
	s = ipv6Like.ReplaceAllString(s, "[ip]")
	return cut(strings.TrimSpace(s), max)
}

func cut(s string, max int) string {
	if r := []rune(s); len(r) > max {
		return string(r[:max-1]) + "…"
	}
	return s
}
