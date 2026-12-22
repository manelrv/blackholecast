package store

import (
	"context"
	"crypto/sha256"
	"errors"
	"time"
)

// Share is the public record behind an own share link (D55): the identity of
// an episode, a podcast or a radio station and the display metadata of the
// page and the preview card. Everything in it is public information about the
// item; nothing identifies who shared it (no user, device or IP), so the table
// has no link to the app's tables.
//
// Fields that do not belong to the kind are empty: an episode has FeedURL,
// EpisodeGUID and optionally PodcastTitle; a podcast FeedURL and optionally
// PodcastGUID; a radio StationID. Empty means absent everywhere (the API
// answers null).
type Share struct {
	Code         string // short opaque id of the link, lower case letters and digits
	Kind         string // one of ShareKinds
	FeedURL      string
	EpisodeGUID  string
	PodcastGUID  string // metadata: a podcast is identified by its feed URL
	StationID    string // stationuuid or "curated:<slug>"
	Title        string // the episode, podcast or station name
	PodcastTitle string // episodes only: the podcast the episode belongs to
	ImageURL     string
	Description  string
	// DurationSeconds is the episode length when the app knew it; 0 means
	// unknown (episodes only; the API answers null).
	DurationSeconds int
	// Tint is the colour bucket (0 to 11) of the cover, set by the share host
	// when it processes the cover (SetShareTint); nil until then, and again
	// when a refresh changes ImageURL.
	Tint      *int
	CreatedAt time.Time
	UpdatedAt time.Time
}

// ShareKinds are the kinds of item that can be shared.
var ShareKinds = []string{"episode", "podcast", "radio"}

// Identity is what makes two shares the same item: the kind plus what names
// the item (episode: feed URL and GUID; podcast: feed URL; radio: station id).
// The same identity always has the same code. The separator is U+001F: feed
// URLs and station ids never hold a control character, so the parts cannot run
// into each other (and Postgres text cannot hold NUL).
func (s Share) Identity() string {
	switch s.Kind {
	case "episode":
		return "episode\x1f" + s.FeedURL + "\x1f" + s.EpisodeGUID
	case "podcast":
		return "podcast\x1f" + s.FeedURL
	}
	return s.Kind + "\x1f" + s.StationID
}

// IdentityHash is the SHA-256 of Identity: what the database keeps unique (the
// identity itself can be longer than an index entry).
func (s Share) IdentityHash() []byte {
	h := sha256.Sum256([]byte(s.Identity()))
	return h[:]
}

// ErrCodeTaken is returned by UpsertShare when the proposed code already
// belongs to another item; the caller proposes another one.
var ErrCodeTaken = errors.New("store: share code taken")

// ErrShareGone is returned by GetShare for a code that was taken down: it
// existed, the maintainer removed it, and the code is never issued again.
var ErrShareGone = errors.New("store: share taken down")

// ErrShareCapReached is returned by UpsertShareCapped for a new item when the
// records created since UTC midnight already number the daily cap; nothing is
// stored.
var ErrShareCapReached = errors.New("store: daily share cap reached")

const (
	// DefaultShareDailyCap is the cap while the backoffice has not set one.
	DefaultShareDailyCap = 1000
	// MaxShareDailyCap is the highest cap the backoffice can set.
	MaxShareDailyCap = 100000
)

// ShareDay is the start (UTC midnight) of the UTC day t falls in: the window
// the daily cap counts.
func ShareDay(t time.Time) time.Time {
	t = t.UTC()
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
}

// ShareStore keeps the share records.
type ShareStore interface {
	// UpsertShare stores s. When a record with the same identity exists it
	// keeps its code and creation time and takes the metadata of s (title,
	// podcast title, image, description, podcast guid, and the duration when
	// s.DurationSeconds is not 0: an unknown one keeps the stored one) with
	// UpdatedAt = now,
	// and created is false; otherwise it is stored with s.Code and
	// CreatedAt = UpdatedAt = now, and created is true. ErrCodeTaken when a
	// new record's code belongs to another item or was taken down (nothing stored). The caller
	// validates s.
	UpsertShare(ctx context.Context, s Share, now time.Time) (stored Share, created bool, err error)
	// UpsertShareCapped is UpsertShare under the global daily cap (S5 of
	// odd/tasks/launch-fixes.md): an item that already has a record is
	// refreshed whatever the count; a new one is stored only when fewer than
	// ShareDailyCap records were created since the UTC midnight before now, and
	// otherwise nothing is stored and the error is ErrShareCapReached. The
	// count and the insert are atomic across concurrent callers and servers, so
	// the cap is never exceeded. A taken-down code answers ErrCodeTaken before
	// the cap is looked at. Records deleted by a takedown no longer count.
	UpsertShareCapped(ctx context.Context, s Share, now time.Time) (stored Share, created bool, err error)
	// ShareDailyCap returns the daily cap: the stored one, or
	// DefaultShareDailyCap when none was set.
	ShareDailyCap(ctx context.Context) (int, error)
	// SetShareDailyCap stores the cap (1 to MaxShareDailyCap) with
	// updated_at = now; *ValidationError, storing nothing, outside the range.
	// It applies to the next UpsertShareCapped, in every process.
	SetShareDailyCap(ctx context.Context, dailyCap int, now time.Time) error
	// CountSharesCreatedSince returns how many records were created at or
	// after since.
	CountSharesCreatedSince(ctx context.Context, since time.Time) (int, error)
	// ClaimShareCapAlert records that the alert of the UTC day (a midnight) is
	// being sent, and reports whether the caller won: true for the first
	// claim of that day, false for the same or an earlier day. Atomic across
	// processes, so one alert goes out per day at most, restarts included.
	ClaimShareCapAlert(ctx context.Context, day time.Time) (bool, error)
	// SetShareTint stores the colour bucket (0 to 11) computed from the cover
	// at imageURL, only when the record still has that cover and a different
	// bucket: changed says whether a row was written. A bucket for a cover the
	// record no longer has, an unknown code or the bucket already stored change
	// nothing and are not errors; a bucket out of range is an error.
	SetShareTint(ctx context.Context, code, imageURL string, tint int) (changed bool, err error)
	// TakeDownShare deletes the record with the code and remembers the code as
	// taken down, as one step: GetShare then answers ErrShareGone, UpsertShare
	// never issues the code again (ErrCodeTaken), and sharing the same item
	// again creates a record with a new code. ErrNotFound, with nothing
	// written, when there is no record with the code (unknown, or already
	// taken down).
	TakeDownShare(ctx context.Context, code string, now time.Time) error
	// GetShare returns the record with the code; ErrNotFound when there is
	// none, ErrShareGone when it was taken down.
	GetShare(ctx context.Context, code string) (Share, error)
	// ListSharesCreatedSince returns up to limit records created at or after
	// since (a refresh of an older record does not count), newest first.
	ListSharesCreatedSince(ctx context.Context, since time.Time, limit int) ([]Share, error)
	// CountShares returns the number of stored records.
	CountShares(ctx context.Context) (int, error)
}
