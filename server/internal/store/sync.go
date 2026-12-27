package store

import (
	"encoding/json"
	"errors"
	"regexp"
	"time"
)

// SyncClockSkew is how far ahead of the server clock an incoming updated_at
// may be; anything later is clamped to the server clock (see ClampUpdatedAt).
const SyncClockSkew = 2 * time.Minute

// SyncPageSize is the most items one sync response carries.
const SyncPageSize = 500

// ErrInvalidCursor is returned by Sync for a cursor greater than the user's
// last sequence number. Nothing is applied.
var ErrInvalidCursor = errors.New("store: invalid cursor")

// guidUserInfoPattern matches an http(s) URL with `user@` or `user:password@`
// in its authority. The app uses the audio URL as the episode identifier for a
// feed without GUIDs, so a private feed's login can be inside it (S8 of
// `odd/tasks/build-22.md`). The scheme is matched in ASCII only, as in the
// app's `guidHasUserInfo`: no Unicode case folding (`httpſ://` is not http).
// Go (RE2) and Postgres read it the same way (`withoutCredentials`).
const guidUserInfoPattern = `^[Hh][Tt][Tt][Pp][Ss]?://[^/?#]*@`

var guidUserInfoRE = regexp.MustCompile(guidUserInfoPattern)

// GUIDHasUserInfo says whether a GUID embeds credentials. Such an item is
// never stored, and a row that an older build stored is never returned by
// Sync: the pull skips it (before the page is cut, so the pagination stays
// exact) and the queue is returned without its entry.
func GUIDHasUserInfo(guid string) bool { return guidUserInfoRE.MatchString(guid) }

// withoutCredentials is the SQL form of !GUIDHasUserInfo(guid), for the pull
// queries of the kinds that carry a guid.
const withoutCredentials = " AND guid !~ '" + guidUserInfoPattern + "'"

// SyncStamp is the pair the merge compares: (UpdatedAt, DeviceID), compared
// lexicographically, the device id bytewise. UpdatedAt is UTC milliseconds.
type SyncStamp struct {
	UpdatedAt int64
	DeviceID  string
}

// After reports whether s is strictly greater than o. Equal stamps are not
// greater: an item with the stored stamp changes nothing.
func (s SyncStamp) After(o SyncStamp) bool {
	return s.UpdatedAt > o.UpdatedAt || (s.UpdatedAt == o.UpdatedAt && s.DeviceID > o.DeviceID)
}

// ClampUpdatedAt limits an incoming updated_at (milliseconds) to the server
// clock plus SyncClockSkew: a later value becomes the server clock itself.
func ClampUpdatedAt(updatedAt int64, now time.Time) int64 {
	if updatedAt > now.Add(SyncClockSkew).UnixMilli() {
		return now.UnixMilli()
	}
	return updatedAt
}

// SyncSubscription is a subscription, or its tombstone when Removed.
type SyncSubscription struct {
	FeedURL string
	Title   string
	AddedAt int64
	Removed bool
	SyncStamp
}

// SyncEpisodeState is the position and played state of one episode.
type SyncEpisodeState struct {
	FeedURL    string
	GUID       string
	PositionMS int64
	Played     bool
	PlayedAt   *int64
	SyncStamp
}

// SyncQueueEntry is one queue slot.
type SyncQueueEntry struct {
	FeedURL string
	GUID    string
}

// SyncQueue is the user's whole queue, merged as one item.
type SyncQueue struct {
	Items []SyncQueueEntry
	SyncStamp
}

// SyncSetting is one playback setting. Value is canonical JSON (a number, a
// boolean or a string), already validated by the caller.
type SyncSetting struct {
	Key   string
	Value json.RawMessage
	SyncStamp
}

// SyncPodcastSettings is the playback settings of one podcast, keyed by feed
// URL (S10). SpeedTenths is the podcast's speed in tenths (5..30, so 12 is
// 1.2x), nil when the podcast uses the global speed. Skip values are seconds.
// TrimLevel (silence trimming: off, light, medium or strong) and VoiceBoost
// are nil when the podcast follows the global setting; the caller has already
// checked the level. SkipSponsorChapters (skip chapters that look like
// sponsor reads, D23) is nil when unset, which reads as off. AutoTranscribe
// ("always" or "never"; the caller has checked it, D35) is nil when the
// podcast follows the general setting.
type SyncPodcastSettings struct {
	FeedURL             string
	SpeedTenths         *int
	SkipIntroSeconds    int
	SkipOutroSeconds    int
	TrimLevel           *string
	VoiceBoost          *bool
	SkipSponsorChapters *bool
	AutoTranscribe      *string
	SyncStamp
}

// ClampListenedAt limits an incoming history listened_at (milliseconds) to
// the server clock plus SyncClockSkew, the same bound as ClampUpdatedAt: a
// later value becomes that bound itself.
func ClampListenedAt(listenedAt int64, now time.Time) int64 {
	if limit := now.Add(SyncClockSkew).UnixMilli(); listenedAt > limit {
		return limit
	}
	return listenedAt
}

// SyncHistory is one listening-history entry (S3), keyed by feed URL and
// GUID, or its tombstone when Removed. The title, image and enclosure fields
// are a snapshot, so the entry means something after the feed drops the
// episode or on a device that never stored it. ImageURL may be empty.
// ListenedAt, PublishedAt are UTC milliseconds; DurationMS is milliseconds.
type SyncHistory struct {
	FeedURL      string
	GUID         string
	ListenedAt   int64
	EpisodeTitle string
	PodcastTitle string
	ImageURL     string
	EnclosureURL string
	DurationMS   int64
	PublishedAt  *int64
	Removed      bool
	SyncStamp
}

// SyncListeningStat is the listening time one device recorded for one podcast
// on one local day (S3), keyed by (Day, FeedURL, DeviceID): only the owning
// device writes its rows, and the merge is whole-item last-write-wins by the
// stamp like every kind. DeviceID is both part of the key and of the stamp.
// Day is YYYY-MM-DD, already validated by the caller; the counters are
// milliseconds (0 to 2^53-1). TrimSavedMS is the time silence trimming saved,
// merged like the other counters (the same row, the same stamp).
type SyncListeningStat struct {
	Day          string
	FeedURL      string
	ListenedMS   int64
	SpeedSavedMS int64
	SkipSavedMS  int64
	TrimSavedMS  int64
	SyncStamp
}

// SyncEpisodeArchive is whether the user hid one episode (S3, D20), keyed by
// feed URL and GUID. It is its own item, merged whole by the stamp, so it never
// shares a record with the position and played state of the episode.
type SyncEpisodeArchive struct {
	FeedURL  string
	GUID     string
	Archived bool
	SyncStamp
}

// SyncSmartList is a saved episode filter (S3), keyed by ID (a lowercase UUID),
// or its tombstone when Removed. Definition is the canonical JSON object of the
// filter, already validated by the caller; the store keeps it as JSON and never
// reads inside it (a database may normalise key order and spacing).
type SyncSmartList struct {
	ID         string
	Name       string
	Colour     string
	Definition json.RawMessage
	Removed    bool
	SyncStamp
}

// SyncBookmark is a saved moment of an episode (S4), keyed by ID (a lowercase
// UUID), or its tombstone when Removed. FeedURL and GUID name the episode,
// PositionMS is the position in milliseconds, Note is text of at most 1000
// characters that may be empty, CreatedAt is UTC milliseconds (clamped like
// ListenedAt, see ClampListenedAt).
type SyncBookmark struct {
	ID         string
	FeedURL    string
	GUID       string
	PositionMS int64
	Note       string
	CreatedAt  int64
	Removed    bool
	SyncStamp
}

// SyncFolder is a group of podcasts of the Library (D24), keyed by ID (a
// lowercase UUID), or its tombstone when Removed. Name, Colour and Icon are
// already validated by the caller; Position is the place in the manual order.
type SyncFolder struct {
	ID       string
	Name     string
	Colour   string
	Icon     string
	Position int64
	Removed  bool
	SyncStamp
}

// SyncPodcastFolder is the folder a podcast is in (D24), keyed by FeedURL.
// FolderID is a lowercase UUID, or nil for a podcast outside any folder. It is
// not checked against the folder items: the two kinds are independent facts.
type SyncPodcastFolder struct {
	FeedURL  string
	FolderID *string
	SyncStamp
}

// SyncEpisodeSort is the episode order of a podcast, keyed by FeedURL, with its
// own stamp (D45). Sort is "newest", "oldest", "longest" or "shortest" (the
// caller has checked it), or nil when the podcast follows the default order.
// It is its own kind so that apps and servers from before it, which write the
// other fields of a podcast with their own stamp, can neither erase it nor be
// confused by it.
type SyncEpisodeSort struct {
	FeedURL string
	Sort    *string
	SyncStamp
}

// SyncRadioFavourite is a favourite radio station (live radio, D52), keyed by
// StationID (the radio-browser stationuuid or a curated "curated:<slug>" id;
// not checked against the catalogue), or its tombstone when Removed. It keeps a
// snapshot of the station, so a favourite survives the station leaving
// radio-browser: Name, StreamURL (http or https, checked by the caller),
// Favicon and CountryCode (nil when unknown; the caller has checked them),
// Languages (never nil in a stored item) and HLS. Position is the place in the
// user's list (0 first).
type SyncRadioFavourite struct {
	StationID   string
	Name        string
	StreamURL   string
	Favicon     *string
	CountryCode *string
	Languages   []string
	HLS         bool
	Position    int64
	Removed     bool
	SyncStamp
}

// SyncGeneratedTranscript is the metadata of a transcript a device made from an
// episode's audio (S9), keyed by ID (the lower-case hex SHA-256 of the
// normalized feed URL, a line feed and the GUID; the caller checks only its
// form), or its tombstone when Removed. Size is the byte length of the
// decompressed WebVTT and SHA256 its lower-case hex SHA-256, which tell a
// device which blob (see BlobStore) the item describes. CreatedAt is UTC
// milliseconds (clamped like ListenedAt, see ClampListenedAt). Platform
// (macos, ios, android, windows or linux; the caller has checked it) is that of
// the device that made the transcript, nil when unknown.
type SyncGeneratedTranscript struct {
	ID        string
	FeedURL   string
	GUID      string
	Language  string
	Model     string
	Size      int64
	SHA256    string
	CreatedAt int64
	Removed   bool
	Platform  *string
	SyncStamp
}

// SyncChanges are the items a request carries.
type SyncChanges struct {
	Subscriptions []SyncSubscription
	EpisodeStates []SyncEpisodeState
	Queue         *SyncQueue
	Settings      []SyncSetting

	PodcastSettings []SyncPodcastSettings
	History         []SyncHistory
	ListeningStats  []SyncListeningStat
	EpisodeArchive  []SyncEpisodeArchive
	SmartList       []SyncSmartList
	Bookmark        []SyncBookmark
	Folder          []SyncFolder
	PodcastFolder   []SyncPodcastFolder
	EpisodeSort     []SyncEpisodeSort
	RadioFavourite  []SyncRadioFavourite

	GeneratedTranscript []SyncGeneratedTranscript
}

// SyncParams describes one sync. Cursor is the last sequence number the
// client has seen (0: none). Limit is the page size (SyncPageSize in the API).
type SyncParams struct {
	UserID  string
	Cursor  int64
	Changes SyncChanges
	Now     time.Time
	Limit   int
}

// SyncChange is one item changed after the cursor; exactly one of the item
// pointers is set.
type SyncChange struct {
	Seq          int64
	Subscription *SyncSubscription
	EpisodeState *SyncEpisodeState
	Queue        *SyncQueue
	Setting      *SyncSetting

	PodcastSettings *SyncPodcastSettings
	History         *SyncHistory
	ListeningStat   *SyncListeningStat
	EpisodeArchive  *SyncEpisodeArchive
	SmartList       *SyncSmartList
	Bookmark        *SyncBookmark
	Folder          *SyncFolder
	PodcastFolder   *SyncPodcastFolder
	EpisodeSort     *SyncEpisodeSort
	RadioFavourite  *SyncRadioFavourite

	GeneratedTranscript *SyncGeneratedTranscript
}

// SyncResult is a page of changes ordered by Seq across kinds. Cursor is the
// highest Seq in it (the request cursor when the page is empty); More means
// items remain after it. StaleBlobs lists once each the ids of the
// generated transcripts the request stored, for BlobStore.DeleteIfStale; it is
// not part of the page.
type SyncResult struct {
	Cursor     int64
	More       bool
	Changes    []SyncChange
	StaleBlobs []string
}
