package store

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func validAnnouncement() Announcement {
	t0 := time.Date(2026, 12, 20, 10, 0, 0, 0, time.UTC)
	return Announcement{
		ID: "maintenance-2026-12-20", Kind: "maintenance", StartsAt: t0, EndsAt: t0.Add(time.Hour),
		Texts: Texts{EN: Text{Title: "Maintenance", Body: "Sync is paused for a while."}},
	}
}

func TestValidateAcceptsAValidAnnouncement(t *testing.T) {
	a := validAnnouncement()
	a.Link = ptr("HTTPS://[2606:4700:4700::1111]:443/dns-query")
	a.Platforms = []string{"ios", "macos"}
	a.MinBuild, a.MaxBuild = ptr(18), ptr(18)
	a.Languages = []string{"en", "ca"}
	a.Texts.ES = &Text{Title: "Mantenimiento", Body: "La sincronización está en pausa."}
	if err := a.Validate(); err != nil {
		t.Fatal(err)
	}
}

func ptr[T any](v T) *T { return &v }

func TestValidateRejectsWithTheFieldName(t *testing.T) {
	for _, c := range []struct {
		name   string
		field  string
		mutate func(*Announcement)
	}{
		{"empty id", "id", func(a *Announcement) { a.ID = "" }},
		{"upper-case id", "id", func(a *Announcement) { a.ID = "Maint" }},
		{"id with a space", "id", func(a *Announcement) { a.ID = "a b" }},
		{"id starting with a hyphen", "id", func(a *Announcement) { a.ID = "-a" }},
		{"id ending with a hyphen", "id", func(a *Announcement) { a.ID = "a-" }},
		{"double hyphen in the id", "id", func(a *Announcement) { a.ID = "a--b" }},
		{"id over 64", "id", func(a *Announcement) { a.ID = strings.Repeat("a", 65) }},
		{"unknown kind", "kind", func(a *Announcement) { a.Kind = "promo" }},
		{"no start", "startsAt", func(a *Announcement) { a.StartsAt = time.Time{} }},
		{"no end", "endsAt", func(a *Announcement) { a.EndsAt = time.Time{} }},
		{"end equals start", "endsAt", func(a *Announcement) { a.EndsAt = a.StartsAt }},
		{"end before start", "endsAt", func(a *Announcement) { a.EndsAt = a.StartsAt.Add(-time.Second) }},
		{"empty English title", "texts.en.title", func(a *Announcement) { a.Texts.EN.Title = "" }},
		{"blank English body", "texts.en.body", func(a *Announcement) { a.Texts.EN.Body = "  " }},
		{"title over 80", "texts.en.title", func(a *Announcement) { a.Texts.EN.Title = strings.Repeat("é", 81) }},
		{"body over 500", "texts.en.body", func(a *Announcement) { a.Texts.EN.Body = strings.Repeat("é", 501) }},
		{"Spanish without a body", "texts.es.body", func(a *Announcement) { a.Texts.ES = &Text{Title: "Hola"} }},
		{"Catalan without a title", "texts.ca.title", func(a *Announcement) { a.Texts.CA = &Text{Body: "Hola"} }},
		{"http link", "link", func(a *Announcement) { a.Link = ptr("http://example.com/") }},
		{"link without a host", "link", func(a *Announcement) { a.Link = ptr("https:///x") }},
		{"link with credentials", "link", func(a *Announcement) { a.Link = ptr("https://u:p@example.com/") }},
		{"link over 2048", "link", func(a *Announcement) { a.Link = ptr("https://example.com/" + strings.Repeat("a", 2040)) }},
		{"link with a bad escape", "link", func(a *Announcement) { a.Link = ptr("https://example.com/%zz") }},
		{"link with a space", "link", func(a *Announcement) { a.Link = ptr("https://example.com/a b") }},
		{"max build over int32", "maxBuild", func(a *Announcement) { a.MaxBuild = ptr(1 << 31) }},
		{"link with an em space", "link", func(a *Announcement) { a.Link = ptr("https://example.com/avant\u2003despr\u00e9s") }},
		{"link with a malformed port", "link", func(a *Announcement) { a.Link = ptr("https://example.com:bad/status") }},
		{"no-break-space-only title", "texts.en.title", func(a *Announcement) { a.Texts.EN.Title = "\u00a0" }},
		{"NUL in the English title", "texts.en.title", func(a *Announcement) { a.Texts.EN.Title = "visible\u0000title" }},
		{"NUL in the English body", "texts.en.body", func(a *Announcement) { a.Texts.EN.Body = "visible\u0000body" }},
		{"NUL in the Catalan title", "texts.ca.title", func(a *Announcement) { a.Texts.CA = &Text{Title: "a\u0000b", Body: "ok"} }},
		{"NUL in the Spanish body", "texts.es.body", func(a *Announcement) { a.Texts.ES = &Text{Title: "ok", Body: "a\u0000b"} }},
		{"NUL in the Spanish title", "texts.es.title", func(a *Announcement) { a.Texts.ES = &Text{Title: "a\u0000b", Body: "ok"} }},
		{"NUL in the Catalan body", "texts.ca.body", func(a *Announcement) { a.Texts.CA = &Text{Title: "ok", Body: "a\u0000b"} }},
		{"NUL in the link", "link", func(a *Announcement) { a.Link = ptr("https://example.com/a\u0000b") }},
		{"empty link", "link", func(a *Announcement) { a.Link = ptr("") }},
		{"unknown platform", "platforms", func(a *Announcement) { a.Platforms = []string{"ios", "web"} }},
		{"repeated platform", "platforms", func(a *Announcement) { a.Platforms = []string{"ios", "ios"} }},
		{"min build 0", "minBuild", func(a *Announcement) { a.MinBuild = ptr(0) }},
		{"max build 0", "maxBuild", func(a *Announcement) { a.MaxBuild = ptr(0) }},
		{"min above max", "minBuild", func(a *Announcement) { a.MinBuild, a.MaxBuild = ptr(20), ptr(19) }},
		{"upper-case language", "languages", func(a *Announcement) { a.Languages = []string{"EN"} }},
		{"long language", "languages", func(a *Announcement) { a.Languages = []string{"english"} }},
		{"repeated language", "languages", func(a *Announcement) { a.Languages = []string{"en", "en"} }},
		{"too many languages", "languages", func(a *Announcement) {
			for _, l := range []string{"aa", "ab", "ac", "ad", "ae", "af", "ag", "ah", "ai", "aj", "ak", "al", "am", "an", "ao", "ap", "aq", "ar", "as", "at", "au"} {
				a.Languages = append(a.Languages, l)
			}
		}},
	} {
		a := validAnnouncement()
		c.mutate(&a)
		err := a.Validate()
		var ve *ValidationError
		if !errors.As(err, &ve) || ve.Field != c.field {
			t.Errorf("%s: err = %v, want a ValidationError on %s", c.name, err, c.field)
		}
	}
}

func TestTextForResolvesTheLanguageWithEnglishFallback(t *testing.T) {
	x := Texts{EN: Text{Title: "en", Body: "en"}, CA: &Text{Title: "ca", Body: "ca"}}
	for lang, want := range map[string]string{"en": "en", "ca": "ca", "es": "en", "fr": "en", "": "en"} {
		if got := x.For(lang); got.Title != want {
			t.Errorf("For(%q) = %q, want %q", lang, got.Title, want)
		}
	}
}
