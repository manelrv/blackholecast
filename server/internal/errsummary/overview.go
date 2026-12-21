package errsummary

import (
	"path"
	"strings"
	"time"
	"unicode"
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

// usageOf names the counted request group of a path ("" when it is none).
// Only fixed names are returned, so nothing else of the path is kept.
func usageOf(p string) string {
	p = path.Clean("/" + p)
	switch p {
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
	}
	if strings.HasPrefix(p, "/v1/radio/stations/") {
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

// plain drops control characters (newlines, escapes, NUL...) and trims, and
// cuts the text to max runes.
func plain(s string, max int) string {
	s = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, s)
	s = strings.TrimSpace(s)
	if r := []rune(s); len(r) > max {
		s = string(r[:max-1]) + "…"
	}
	return s
}
