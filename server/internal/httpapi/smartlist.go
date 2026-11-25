package httpapi

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"math/big"
	"strings"
	"unicode"
	"unicode/utf8"
)

// Limits of a smart list (S3), the `smart_list` kind of POST /v1/sync.
const (
	maxSmartListNameRunes   = 80
	maxSmartListDefinition  = 64 << 10 // bytes of the definition as sent
	maxSmartListPodcasts    = 500
	maxSmartListWords       = 20
	maxSmartListWordRunes   = 40
	maxSmartListMinutes     = 1440
	maxSmartListWithinDays  = 3650
	maxSmartListLimit       = 500
	maxSmartListKeep        = 100
	smartListUUIDLength     = 36
	smartListDefinitionKeys = 14
)

var smartListColours = map[string]bool{"mist": true, "sky": true, "sage": true, "sand": true, "rose": true, "violet": true}

var smartListSorts = map[string]bool{"newest": true, "oldest": true, "shortest": true, "longest": true}

var smartListStates = map[string]bool{"unplayed": true, "in_progress": true, "played": true}

// smartListDefinition is the canonical form of a definition: its keys in this
// order, nulls explicit, empty word lists as []; the optional `folders` comes
// last and is left out when the definition had none.
type smartListDefinition struct {
	Podcasts            []string `json:"podcasts"`
	States              []string `json:"states"`
	DownloadedOnly      bool     `json:"downloaded_only"`
	IncludeArchived     bool     `json:"include_archived"`
	MinMinutes          *int     `json:"min_minutes"`
	MaxMinutes          *int     `json:"max_minutes"`
	PublishedWithinDays *int     `json:"published_within_days"`
	IncludeWords        []string `json:"include_words"`
	ExcludeWords        []string `json:"exclude_words"`
	Sort                string   `json:"sort"`
	Limit               *int     `json:"limit"`
	AutoDownload        bool     `json:"auto_download"`
	Keep                *int     `json:"keep"`
	NotifyNew           bool     `json:"notify_new"`
	Folders             []string `json:"folders,omitempty"` // optional (D24): left out when absent
}

// validSmartListID accepts the lowercase canonical form of a UUID only
// (8-4-4-4-12 hexadecimal digits), so one list has one key.
func validSmartListID(s string) bool {
	if len(s) != smartListUUIDLength {
		return false
	}
	for i := 0; i < len(s); i++ {
		switch c := s[i]; {
		case i == 8 || i == 13 || i == 18 || i == 23:
			if c != '-' {
				return false
			}
		case (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'):
		default:
			return false
		}
	}
	return true
}

// validPlainText is 1..max characters of valid UTF-8 without control characters.
func validPlainText(s string, max int) bool {
	n := utf8.RuneCountInString(s)
	return n >= 1 && n <= max && utf8.ValidString(s) && strings.IndexFunc(s, unicode.IsControl) < 0
}

func validSmartListName(s string) bool { return validPlainText(s, maxSmartListNameRunes) }

// smartListBool reads a JSON true or false (never null).
func smartListBool(raw json.RawMessage) (bool, bool) {
	switch string(bytes.TrimSpace(raw)) {
	case "true":
		return true, true
	case "false":
		return false, true
	}
	return false, false
}

// smartListInt reads null (nil) or an exact integer from min to max.
func smartListInt(raw json.RawMessage, min, max int64) (*int, bool) {
	if string(bytes.TrimSpace(raw)) == "null" {
		return nil, true
	}
	r, ok := settingNumber(raw)
	if !ok || !r.IsInt() || r.Num().Cmp(big.NewInt(min)) < 0 || r.Num().Cmp(big.NewInt(max)) > 0 {
		return nil, false
	}
	v := int(r.Num().Int64())
	return &v, true
}

// smartListWords reads an array of 0..20 words, each 1..40 characters.
func smartListWords(raw json.RawMessage) ([]string, bool) {
	if string(bytes.TrimSpace(raw)) == "null" {
		return nil, false
	}
	words := []string{}
	if json.Unmarshal(raw, &words) != nil || len(words) > maxSmartListWords {
		return nil, false
	}
	for _, w := range words {
		if !validPlainText(w, maxSmartListWordRunes) {
			return nil, false
		}
	}
	return words, true
}

// parseSmartListDefinition checks a definition strictly and returns it in
// canonical form: a JSON object with exactly the 14 known keys (matched
// case-sensitively, none missing, none extra) plus the optional `folders`, each
// of the right type and within its bounds. Keys that may be null still have to
// be present.
func parseSmartListDefinition(raw json.RawMessage) (json.RawMessage, bool) {
	if len(raw) > maxSmartListDefinition {
		return nil, false
	}
	return canonicalizeSmartListDefinition(raw)
}

// canonicalizeSmartListDefinition is parseSmartListDefinition without the size
// limit of a request: the limit is on the definition as sent, and a stored
// one (jsonb adds whitespace) may be larger.
func canonicalizeSmartListDefinition(raw json.RawMessage) (json.RawMessage, bool) {
	if len(raw) == 0 || hasDuplicateMemberNames(raw) {
		return nil, false
	}
	var m map[string]json.RawMessage
	if json.Unmarshal(raw, &m) != nil || m == nil {
		return nil, false
	}
	// The map has 14 keys, or 15 with `folders`, and each of the 14 known keys
	// is required below, so there is no unknown (or case-variant) key.
	_, hasFolders := m["folders"]
	if len(m) != smartListDefinitionKeys+boolInt(hasFolders) {
		return nil, false
	}
	need := func(k string) json.RawMessage { return m[k] }
	var d smartListDefinition
	var ok bool

	if p := need("podcasts"); p == nil {
		return nil, false
	} else if string(bytes.TrimSpace(p)) != "null" {
		var urls []string
		if json.Unmarshal(p, &urls) != nil || len(urls) < 1 || len(urls) > maxSmartListPodcasts {
			return nil, false
		}
		for _, u := range urls {
			if !validHistoryURL(u) {
				return nil, false
			}
		}
		d.Podcasts = urls
	}

	st := need("states")
	if st == nil || string(bytes.TrimSpace(st)) == "null" {
		return nil, false
	}
	var states []string
	if json.Unmarshal(st, &states) != nil || len(states) < 1 || len(states) > len(smartListStates) {
		return nil, false
	}
	seen := map[string]bool{}
	for _, s := range states {
		if !smartListStates[s] || seen[s] {
			return nil, false
		}
		seen[s] = true
	}
	d.States = states

	for _, f := range []struct {
		key string
		to  *bool
	}{{"downloaded_only", &d.DownloadedOnly}, {"include_archived", &d.IncludeArchived}, {"auto_download", &d.AutoDownload}, {"notify_new", &d.NotifyNew}} {
		if m[f.key] == nil {
			return nil, false
		}
		if *f.to, ok = smartListBool(m[f.key]); !ok {
			return nil, false
		}
	}

	for _, f := range []struct {
		key      string
		min, max int64
		to       **int
	}{
		{"min_minutes", 0, maxSmartListMinutes, &d.MinMinutes}, {"max_minutes", 0, maxSmartListMinutes, &d.MaxMinutes},
		{"published_within_days", 1, maxSmartListWithinDays, &d.PublishedWithinDays},
		{"limit", 1, maxSmartListLimit, &d.Limit}, {"keep", 1, maxSmartListKeep, &d.Keep},
	} {
		if m[f.key] == nil {
			return nil, false
		}
		if *f.to, ok = smartListInt(m[f.key], f.min, f.max); !ok {
			return nil, false
		}
	}
	if d.MinMinutes != nil && d.MaxMinutes != nil && *d.MinMinutes > *d.MaxMinutes {
		return nil, false
	}
	if d.AutoDownload && d.Keep == nil {
		return nil, false
	}

	for _, f := range []struct {
		key string
		to  *[]string
	}{{"include_words", &d.IncludeWords}, {"exclude_words", &d.ExcludeWords}} {
		if m[f.key] == nil {
			return nil, false
		}
		if *f.to, ok = smartListWords(m[f.key]); !ok {
			return nil, false
		}
	}

	sort := need("sort")
	if sort == nil || json.Unmarshal(sort, &d.Sort) != nil || !smartListSorts[d.Sort] {
		return nil, false
	}

	if hasFolders {
		if d.Folders, ok = smartListFolders(m["folders"]); !ok {
			return nil, false
		}
	}

	out, err := json.Marshal(d)
	return out, err == nil
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// smartListFolders reads the optional folders filter: 1 to 50 distinct folder
// ids in lower-case canonical form (never null, never empty).
func smartListFolders(raw json.RawMessage) ([]string, bool) {
	if string(bytes.TrimSpace(raw)) == "null" {
		return nil, false
	}
	var ids []string
	if json.Unmarshal(raw, &ids) != nil || len(ids) < 1 || len(ids) > maxSmartListFolders {
		return nil, false
	}
	seen := map[string]bool{}
	for _, id := range ids {
		if !validSmartListID(id) || seen[id] {
			return nil, false
		}
		seen[id] = true
	}
	return ids, true
}

// canonicalSmartListDefinition writes a stored definition in the canonical key
// order (jsonb does not keep it). A stored value that does not parse, which
// the API never writes, is returned as it is, and only the operation is logged
// (never a value).
func canonicalSmartListDefinition(raw json.RawMessage, logger *slog.Logger) json.RawMessage {
	if out, ok := canonicalizeSmartListDefinition(raw); ok {
		return out
	}
	logger.Error("stored value failed validation", "op", "smart_list_definition")
	return raw
}

// hasDuplicateMemberNames reports whether any JSON object in raw repeats a
// member name (at any depth). Malformed input reports false: the decoder that
// follows rejects it.
func hasDuplicateMemberNames(raw []byte) bool {
	type frame struct {
		names      map[string]bool // nil for an array
		expectName bool
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	var stack []*frame
	for {
		tok, err := dec.Token()
		if err != nil {
			return false
		}
		if n := len(stack); n > 0 && stack[n-1].names != nil && stack[n-1].expectName {
			if name, ok := tok.(string); ok { // else the closing brace of the object
				if stack[n-1].names[name] {
					return true
				}
				stack[n-1].names[name] = true
				stack[n-1].expectName = false
				continue
			}
		}
		if d, ok := tok.(json.Delim); ok && (d == '}' || d == ']') {
			stack = stack[:len(stack)-1]
		}
		// The token is a value (or ends one): the enclosing object wants a name next.
		if n := len(stack); n > 0 {
			stack[n-1].expectName = stack[n-1].names != nil
		}
		if d, ok := tok.(json.Delim); ok && (d == '{' || d == '[') {
			f := &frame{}
			if d == '{' {
				f.names, f.expectName = map[string]bool{}, true
			}
			stack = append(stack, f)
		}
	}
}
