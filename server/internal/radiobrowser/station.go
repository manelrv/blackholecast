package radiobrowser

import (
	"net/url"
	"strings"
	"unicode"
)

const (
	maxURLBytes = 2048
	maxTags     = 10
	maxBitrate  = 1024 // kbit/s; larger values are bit/s or garbage
)

// rawStation is the part of radio-browser's station object we read.
type rawStation struct {
	UUID          string `json:"stationuuid"`
	Name          string `json:"name"`
	URL           string `json:"url"`
	URLResolved   string `json:"url_resolved"`
	Homepage      string `json:"homepage"`
	Favicon       string `json:"favicon"`
	Tags          string `json:"tags"`
	CountryCode   string `json:"countrycode"`
	Language      string `json:"language"`
	LanguageCodes string `json:"languagecodes"`
	Codec         string `json:"codec"`
	Bitrate       int    `json:"bitrate"`
	HLS           int    `json:"hls"`
	LastCheckOK   int    `json:"lastcheckok"`
}

// mapStations keeps the stations that can be played: last check succeeded,
// an id, a name and an http(s) stream URL. Order is upstream's.
func mapStations(raw []rawStation) []Station {
	out := make([]Station, 0, len(raw))
	for _, r := range raw {
		if s, ok := r.station(); ok {
			out = append(out, s)
		}
	}
	return out
}

func (r rawStation) station() (Station, bool) {
	name := strings.TrimSpace(r.Name)
	stream := pickStream(r.URLResolved, r.URL)
	if r.LastCheckOK != 1 || r.UUID == "" || name == "" || stream == "" {
		return Station{}, false
	}
	s := Station{ID: r.UUID, Name: name, StreamURL: stream, Tags: splitList(r.Tags, maxTags), HLS: r.HLS == 1}
	if h := webURL(r.Homepage, false); h != "" {
		s.Homepage = &h
	}
	if f := webURL(r.Favicon, true); f != "" {
		s.Favicon = &f
	}
	if cc := strings.ToUpper(strings.TrimSpace(r.CountryCode)); len(cc) == 2 && isLetters(cc) {
		s.CountryCode = &cc
	}
	s.Languages = splitList(r.LanguageCodes, 0)
	if len(s.Languages) == 0 {
		s.Languages = splitList(r.Language, 0)
	}
	if c := strings.TrimSpace(r.Codec); c != "" && !strings.EqualFold(c, "unknown") {
		s.Codec = &c
	}
	if r.Bitrate > 0 && r.Bitrate <= maxBitrate {
		b := r.Bitrate
		s.Bitrate = &b
	}
	return s, true
}

// pickStream prefers an https URL among the ones radio-browser offers (the
// resolved one, then the original), else an http one; "" when neither is a
// usable http(s) URL.
func pickStream(resolved, original string) string {
	var http string
	for _, c := range []string{resolved, original} {
		u := webURL(c, false)
		switch {
		case strings.HasPrefix(u, "https://"):
			return u
		case u != "" && http == "":
			http = u
		}
	}
	return http
}

// webURL returns s trimmed when it is an absolute http(s) URL (https only when
// httpsOnly) with a host, no userinfo and no control characters; else "".
func webURL(s string, httpsOnly bool) string {
	s = strings.TrimSpace(s)
	if s == "" || len(s) > maxURLBytes || strings.IndexFunc(s, unicode.IsControl) >= 0 {
		return ""
	}
	u, err := url.Parse(s)
	if err != nil || u.Host == "" || u.User != nil {
		return ""
	}
	switch strings.ToLower(u.Scheme) {
	case "https":
		return s
	case "http":
		if !httpsOnly {
			return s
		}
	}
	return ""
}

// splitList splits a comma-separated list into trimmed, lower-case, distinct,
// non-empty items (at most max when max > 0).
func splitList(s string, max int) []string {
	out := []string{}
	seen := map[string]bool{}
	for _, p := range strings.Split(s, ",") {
		p = strings.ToLower(strings.TrimSpace(p))
		if p == "" || seen[p] {
			continue
		}
		seen[p] = true
		out = append(out, p)
		if max > 0 && len(out) == max {
			break
		}
	}
	return out
}

func isLetters(s string) bool {
	for _, r := range s {
		if r < 'A' || r > 'Z' {
			return false
		}
	}
	return true
}
