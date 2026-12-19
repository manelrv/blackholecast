package store

import (
	"context"
	"errors"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"
)

// Announcement is a message the maintainer publishes to the apps (D53, S4),
// kept in the admin schema apart from the app's tables. It is current while
// StartsAt <= now < EndsAt.
type Announcement struct {
	ID        string // slug; the app stores it on the device when dismissed, so it never changes
	Kind      string // one of AnnouncementKinds
	Critical  bool   // shown as a banner that cannot be dismissed, while it is current
	StartsAt  time.Time
	EndsAt    time.Time
	Texts     Texts
	Link      *string  // https URL, optional
	Platforms []string // subset of AnnouncementPlatforms; empty = all
	MinBuild  *int     // inclusive, optional
	MaxBuild  *int     // inclusive, optional
	Languages []string // lower-case language codes the announcement is limited to; empty = all
	CreatedAt time.Time
	UpdatedAt time.Time
}

// Text is the title and body of an announcement in one language.
type Text struct {
	Title string
	Body  string
}

// Texts holds the texts per language: English is required and is the
// fallback; Spanish and Catalan are optional.
type Texts struct {
	EN Text
	ES *Text
	CA *Text
}

// For returns the text for a language code ("es", "ca"), English when there is
// none for it (or lang is empty or unknown).
func (x Texts) For(lang string) Text {
	switch {
	case lang == "es" && x.ES != nil:
		return *x.ES
	case lang == "ca" && x.CA != nil:
		return *x.CA
	}
	return x.EN
}

// AnnouncementQuery says who is asking. The zero value is an app that sent
// nothing: it only gets the announcements with no platform, build or language
// restriction. Build is 0 when unknown.
type AnnouncementQuery struct {
	Platform string
	Build    int
	Lang     string
}

// Kinds and platforms an announcement may have.
var (
	AnnouncementKinds     = []string{"maintenance", "outage", "feature", "update", "info"}
	AnnouncementPlatforms = []string{"ios", "android", "macos", "windows", "linux"}
)

// Limits of an announcement; the migration (0022) has the same ones.
const (
	MaxAnnouncementIDLen     = 64
	MaxAnnouncementTitle     = 80
	MaxAnnouncementBody      = 500
	MaxAnnouncementLink      = 2048
	MaxAnnouncementLanguages = 20
	maxAnnouncementBuild     = 1<<31 - 1 // a Postgres integer
)

var (
	announcementID   = regexp.MustCompile(`^[a-z0-9]+(-[a-z0-9]+)*$`)
	announcementLang = regexp.MustCompile(`^[a-z]{2,3}$`)
	// announcementLink is the rule of the link CHECK in migration 0022, the
	// same expression on both sides and no locale in either: scheme https (any
	// case), a host (a name, or an IPv6 literal in brackets), an optional port of 1 to 5 digits, no credentials, then
	// only printable ASCII URL characters (RFC 3986 unreserved and reserved)
	// with every % starting a two-digit escape. Anything else, an accented
	// letter or an em space for instance, must be percent-encoded.
	announcementLink = regexp.MustCompile(`^[Hh][Tt][Tt][Pp][Ss]://(([A-Za-z0-9._~!$&'()*+,;=-]|%[0-9A-Fa-f]{2})+|\[[0-9A-Fa-f:.]+\])(:[0-9]{1,5})?([/?#]([]A-Za-z0-9._~:/?#[@!$&'()*+,;=-]|%[0-9A-Fa-f]{2})*)?$`)
	// announcementBlank is text made only of white space, from the list of
	// Go's unicode.IsSpace written out (the migration's is_text has the same
	// code points, so neither side depends on a locale or a Unicode table).
	announcementBlank = regexp.MustCompile(`^[\t\n\v\f\r \x{85}\x{A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}]*$`)
)

// ErrAlreadyExists is returned by CreateAnnouncement when the id is taken.
var ErrAlreadyExists = errors.New("store: already exists")

// ValidationError says which field of an announcement is not valid. Field is
// the JSON-like name ("id", "endsAt", "texts.es.body", ...) and Reason a short
// sentence the backoffice can show next to it.
type ValidationError struct {
	Field  string
	Reason string
}

func (e *ValidationError) Error() string { return "store: invalid " + e.Field + ": " + e.Reason }

func invalid(field, reason string) error { return &ValidationError{Field: field, Reason: reason} }

// Validate checks the announcement the way the database constraints do,
// returning a *ValidationError for the first field that is not valid.
func (a Announcement) Validate() error {
	if len(a.ID) > MaxAnnouncementIDLen || !announcementID.MatchString(a.ID) {
		return invalid("id", "must be 1 to 64 lower-case letters, digits and single hyphens, not starting or ending with a hyphen")
	}
	if !slices.Contains(AnnouncementKinds, a.Kind) {
		return invalid("kind", "must be one of "+strings.Join(AnnouncementKinds, ", "))
	}
	if a.StartsAt.IsZero() {
		return invalid("startsAt", "is required")
	}
	if a.EndsAt.IsZero() {
		return invalid("endsAt", "is required")
	}
	if !a.EndsAt.After(a.StartsAt) {
		return invalid("endsAt", "must be after the start")
	}
	if err := validText("texts.en", a.Texts.EN); err != nil {
		return err
	}
	for lang, t := range map[string]*Text{"es": a.Texts.ES, "ca": a.Texts.CA} {
		if t == nil {
			continue
		}
		if err := validText("texts."+lang, *t); err != nil {
			return err
		}
	}
	if a.Link != nil {
		if len(*a.Link) > MaxAnnouncementLink || !announcementLink.MatchString(*a.Link) {
			return invalid("link", "must be an https URL of at most 2048 bytes, without credentials, in ASCII (anything else percent-encoded)")
		}
	}
	if err := validSet("platforms", a.Platforms, func(p string) bool { return slices.Contains(AnnouncementPlatforms, p) },
		"must be some of "+strings.Join(AnnouncementPlatforms, ", "), len(AnnouncementPlatforms)); err != nil {
		return err
	}
	if a.MinBuild != nil && (*a.MinBuild < 1 || *a.MinBuild > maxAnnouncementBuild) {
		return invalid("minBuild", "must be between 1 and 2147483647")
	}
	if a.MaxBuild != nil && (*a.MaxBuild < 1 || *a.MaxBuild > maxAnnouncementBuild) {
		return invalid("maxBuild", "must be between 1 and 2147483647")
	}
	if a.MinBuild != nil && a.MaxBuild != nil && *a.MinBuild > *a.MaxBuild {
		return invalid("minBuild", "must not be above the maximum build")
	}
	return validSet("languages", a.Languages, announcementLang.MatchString,
		"must be lower-case language codes of 2 or 3 letters", MaxAnnouncementLanguages)
}

func validText(field string, t Text) error {
	// Postgres refuses NUL in text before any CHECK runs.
	if strings.ContainsRune(t.Title, 0) {
		return invalid(field+".title", "must not contain a NUL character")
	}
	if strings.ContainsRune(t.Body, 0) {
		return invalid(field+".body", "must not contain a NUL character")
	}
	if announcementBlank.MatchString(t.Title) || utf8.RuneCountInString(t.Title) > MaxAnnouncementTitle {
		return invalid(field+".title", "must be 1 to 80 characters")
	}
	if announcementBlank.MatchString(t.Body) || utf8.RuneCountInString(t.Body) > MaxAnnouncementBody {
		return invalid(field+".body", "must be 1 to 500 characters")
	}
	return nil
}

func validSet(field string, values []string, ok func(string) bool, reason string, max int) error {
	if len(values) > max {
		return invalid(field, reason)
	}
	seen := map[string]bool{}
	for _, v := range values {
		if !ok(v) || seen[v] {
			return invalid(field, reason+", each once")
		}
		seen[v] = true
	}
	return nil
}

// Current reports whether the announcement is shown to q at now: inside its
// window and not excluded by a platform, build or language restriction. The
// Postgres query says the same in SQL; the contract suite holds both to it.
func (a Announcement) Current(now time.Time, q AnnouncementQuery) bool {
	if now.Before(a.StartsAt) || !now.Before(a.EndsAt) {
		return false
	}
	if len(a.Platforms) > 0 && !slices.Contains(a.Platforms, q.Platform) {
		return false
	}
	if a.MinBuild != nil || a.MaxBuild != nil {
		if q.Build < 1 || (a.MinBuild != nil && q.Build < *a.MinBuild) || (a.MaxBuild != nil && q.Build > *a.MaxBuild) {
			return false
		}
	}
	return len(a.Languages) == 0 || slices.Contains(a.Languages, q.Lang)
}

// SortCurrent orders announcements for display: critical first, then the
// newest start, then id.
func SortCurrent(list []Announcement) {
	slices.SortFunc(list, func(a, b Announcement) int {
		switch {
		case a.Critical != b.Critical:
			if a.Critical {
				return -1
			}
			return 1
		case !a.StartsAt.Equal(b.StartsAt):
			return b.StartsAt.Compare(a.StartsAt)
		}
		return strings.Compare(a.ID, b.ID)
	})
}

// SortAll orders announcements for the backoffice list: newest start first,
// then id.
func SortAll(list []Announcement) {
	slices.SortFunc(list, func(a, b Announcement) int {
		if !a.StartsAt.Equal(b.StartsAt) {
			return b.StartsAt.Compare(a.StartsAt)
		}
		return strings.Compare(a.ID, b.ID)
	})
}

// AnnouncementStore keeps the announcements (admin schema). The app reads the
// current ones; the backoffice creates, edits and deletes them. Nothing here
// knows who reads an announcement. Create and Update validate first (a
// *ValidationError, nothing stored).
type AnnouncementStore interface {
	// ListCurrentAnnouncements returns the announcements shown to q at now,
	// critical first, then newest start, then id. Never nil.
	ListCurrentAnnouncements(ctx context.Context, now time.Time, q AnnouncementQuery) ([]Announcement, error)
	// ListAnnouncements returns every announcement, past and future ones
	// included, newest start first, then id. Never nil.
	ListAnnouncements(ctx context.Context) ([]Announcement, error)
	// GetAnnouncement returns one; ErrNotFound when there is none.
	GetAnnouncement(ctx context.Context, id string) (Announcement, error)
	// CreateAnnouncement stores a new one with CreatedAt = UpdatedAt = now
	// (those fields of a are ignored); ErrAlreadyExists when the id is taken.
	CreateAnnouncement(ctx context.Context, a Announcement, now time.Time) error
	// UpdateAnnouncement replaces every field of the one with a.ID except its
	// id and CreatedAt, and sets UpdatedAt = now; ErrNotFound when there is
	// none.
	UpdateAnnouncement(ctx context.Context, a Announcement, now time.Time) error
	// DeleteAnnouncement removes one; ErrNotFound when there is none.
	DeleteAnnouncement(ctx context.Context, id string) error
}
