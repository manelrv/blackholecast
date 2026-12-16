package radiobrowser

import "strings"

// languages maps the ISO 639-1 codes of the app's languages (and the other
// ones radio-browser lists often) to the English name radio-browser filters
// by, and to the other spellings its stations use in their language field.
var languages = map[string]struct {
	name    string
	aliases []string
}{
	"en": {"english", []string{"inglés", "ingles", "anglès", "angles"}},
	"es": {"spanish", []string{"español", "espanol", "espaňol", "castellano", "castilian", "castellà", "castella"}},
	"ca": {"catalan", []string{"catalán", "catala", "català", "valencian", "valencià"}},
	"eu": {"basque", []string{"euskera", "euskara"}},
	"gl": {"galician", []string{"gallego", "galego"}},
	"fr": {"french", []string{"français", "francais", "francés"}},
	"de": {"german", []string{"deutsch", "alemán"}},
	"it": {"italian", []string{"italiano"}},
	"pt": {"portuguese", []string{"português", "portugues", "portugués"}},
}

// LanguageName returns the language name radio-browser filters by for a
// language code (en, es, ca...). Anything else is returned as given, lower
// case, so a caller may also pass a name.
func LanguageName(code string) string {
	code = strings.ToLower(strings.TrimSpace(code))
	if l, ok := languages[code]; ok {
		return l.name
	}
	return code
}

// HasLanguage reports whether a station's languages (as in Station.Languages:
// codes when radio-browser has them, else names) include the language, given
// as a code (ca) or a name (catalan).
func HasLanguage(stationLanguages []string, code string) bool {
	code = strings.ToLower(strings.TrimSpace(code))
	l, known := languages[code]
	if !known { // a language name (catalan) stands for its code (ca)
		for c, entry := range languages {
			if entry.name == code {
				code, l, known = c, entry, true
				break
			}
		}
	}
	for _, s := range stationLanguages {
		if s == code {
			return true
		}
		if !known {
			continue
		}
		if s == l.name {
			return true
		}
		for _, a := range l.aliases {
			if s == a {
				return true
			}
		}
	}
	return false
}
