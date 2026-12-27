package httpapi

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"blackholecast/server/internal/store"
)

// Limits of POST /v1/sync (contract: server/api/openapi.yaml). A request over
// any of them is a 400 invalid_request and nothing is applied.
const (
	maxSyncBody          = 1 << 20
	maxSyncItems         = 1000 // subscriptions + episode states + settings + podcast settings + history + listening stats + episode archive + smart lists + bookmarks + folders + podcast folders + episode sorts + radio favourites + generated transcripts + (queue ? 1 : 0)
	maxFeedURLBytes      = 2048
	maxGUIDBytes         = 1024
	maxEpisodeKeyBytes   = 2500 // feed URL + GUID: the primary key must fit a btree row
	maxTitleRunes        = 512
	maxSyncDeviceRunes   = 64
	maxQueueEntries      = 500
	maxBookmarkNoteRunes = 1000
	maxStatCounter       = 1<<53 - 1 // the largest integer every JSON client reads exactly

	maxTranscriptLanguageRunes = 16
	maxTranscriptModelRunes    = 64

	maxFavouriteStationIDRunes = 128
	maxFavouriteNameRunes      = 200
	maxFavouriteLanguages      = 10
	maxFavouriteLanguageRunes  = 32
)

// ---- request ----

type syncRequest struct {
	Cursor  *string      `json:"cursor"`
	Changes *syncChanges `json:"changes"`
}

type syncChanges struct {
	Subscriptions []syncSubscriptionIn `json:"subscriptions"`
	EpisodeStates []syncEpisodeStateIn `json:"episode_states"`
	Queue         *syncQueueIn         `json:"queue"`
	Settings      []syncSettingIn      `json:"settings"`

	PodcastSettings []syncPodcastSettingsIn `json:"podcast_settings"`
	History         []syncHistoryIn         `json:"history"`
	ListeningStats  []syncListeningStatIn   `json:"listening_stats"`
	EpisodeArchive  []syncEpisodeArchiveIn  `json:"episode_archive"`
	SmartList       []syncSmartListIn       `json:"smart_list"`
	Bookmark        []syncBookmarkIn        `json:"bookmark"`
	Folder          []syncFolderIn          `json:"folder"`
	PodcastFolder   []syncPodcastFolderIn   `json:"podcast_folder"`
	EpisodeSort     []syncEpisodeSortIn     `json:"episode_sort"`
	RadioFavourite  []syncRadioFavouriteIn  `json:"radio_favourite"`

	GeneratedTranscript []syncGeneratedTranscriptIn `json:"generated_transcript"`
}

type syncSubscriptionIn struct {
	FeedURL   *string `json:"feed_url"`
	Title     *string `json:"title"`
	AddedAt   *int64  `json:"added_at"`
	Removed   *bool   `json:"removed"`
	UpdatedAt *int64  `json:"updated_at"`
	DeviceID  *string `json:"device_id"`
}

type syncEpisodeStateIn struct {
	FeedURL    *string `json:"feed_url"`
	GUID       *string `json:"guid"`
	PositionMS *int64  `json:"position_ms"`
	Played     *bool   `json:"played"`
	PlayedAt   *int64  `json:"played_at"`
	UpdatedAt  *int64  `json:"updated_at"`
	DeviceID   *string `json:"device_id"`
}

type syncQueueEntryIn struct {
	FeedURL *string `json:"feed_url"`
	GUID    *string `json:"guid"`
}

type syncQueueIn struct {
	Items     *[]syncQueueEntryIn `json:"items"`
	UpdatedAt *int64              `json:"updated_at"`
	DeviceID  *string             `json:"device_id"`
}

type syncSettingIn struct {
	Name      *string      `json:"key"`
	Value     optionalJSON `json:"value"`
	UpdatedAt *int64       `json:"updated_at"`
	DeviceID  *string      `json:"device_id"`
}

// syncPodcastSettingsIn keeps the numbers as raw JSON: they are checked by
// their exact decimal value (see settingNumber). Speed must be present, as a
// number or an explicit null (the podcast uses the global speed). TrimLevel
// and VoiceBoost are optional: an omitted key and an explicit null both mean
// "follow the global setting", so an app from before them keeps syncing.
// SkipSponsorChapters is optional the same way: omitted or null means off.
// AutoTranscribe too: omitted or null means the podcast follows the general
// setting; otherwise always or never.
type syncPodcastSettingsIn struct {
	FeedURL             *string         `json:"feed_url"`
	Speed               optionalJSON    `json:"speed"`
	SkipIntroSeconds    json.RawMessage `json:"skip_intro_seconds"`
	SkipOutroSeconds    json.RawMessage `json:"skip_outro_seconds"`
	TrimLevel           *string         `json:"trim_level"`
	VoiceBoost          *bool           `json:"voice_boost"`
	SkipSponsorChapters *bool           `json:"skip_sponsor_chapters"`
	AutoTranscribe      *string         `json:"auto_transcribe"`
	UpdatedAt           *int64          `json:"updated_at"`
	DeviceID            *string         `json:"device_id"`
}

// syncHistoryIn is a listening-history entry (S3). published_at may be null.
type syncHistoryIn struct {
	FeedURL      *string `json:"feed_url"`
	GUID         *string `json:"guid"`
	ListenedAt   *int64  `json:"listened_at"`
	EpisodeTitle *string `json:"episode_title"`
	PodcastTitle *string `json:"podcast_title"`
	ImageURL     *string `json:"image_url"`
	EnclosureURL *string `json:"enclosure_url"`
	DurationMS   *int64  `json:"duration_ms"`
	PublishedAt  *int64  `json:"published_at"`
	Removed      *bool   `json:"removed"`
	UpdatedAt    *int64  `json:"updated_at"`
	DeviceID     *string `json:"device_id"`
}

// syncListeningStatIn is the listening time of one device for one podcast on
// one local day (S3). The key is day, feed_url and device_id. TrimSavedMS is
// optional (an omitted key or null is 0), so an app from before it keeps syncing.
type syncListeningStatIn struct {
	Day          *string `json:"day"`
	FeedURL      *string `json:"feed_url"`
	DeviceID     *string `json:"device_id"`
	ListenedMS   *int64  `json:"listened_ms"`
	SpeedSavedMS *int64  `json:"speed_saved_ms"`
	SkipSavedMS  *int64  `json:"skip_saved_ms"`
	TrimSavedMS  *int64  `json:"trim_saved_ms"`
	UpdatedAt    *int64  `json:"updated_at"`
}

// syncEpisodeArchiveIn is whether one episode is archived (S3, D20), its own
// item so that it never shares a record with the episode state.
type syncEpisodeArchiveIn struct {
	FeedURL   *string `json:"feed_url"`
	GUID      *string `json:"guid"`
	Archived  *bool   `json:"archived"`
	UpdatedAt *int64  `json:"updated_at"`
	DeviceID  *string `json:"device_id"`
}

// syncSmartListIn is a smart list (S3), or its tombstone. The definition stays
// raw JSON: parseSmartListDefinition checks it key by key.
type syncSmartListIn struct {
	ID         *string         `json:"id"`
	Name       *string         `json:"name"`
	Colour     *string         `json:"colour"`
	Definition json.RawMessage `json:"definition"`
	Removed    *bool           `json:"removed"`
	UpdatedAt  *int64          `json:"updated_at"`
	DeviceID   *string         `json:"device_id"`
}

// syncBookmarkIn is a bookmark (S4), or its tombstone. The key is id. The note
// may be an empty string but never null.
type syncBookmarkIn struct {
	ID         *string `json:"id"`
	FeedURL    *string `json:"feed_url"`
	GUID       *string `json:"guid"`
	PositionMS *int64  `json:"position_ms"`
	Note       *string `json:"note"`
	CreatedAt  *int64  `json:"created_at"`
	Removed    *bool   `json:"removed"`
	UpdatedAt  *int64  `json:"updated_at"`
	DeviceID   *string `json:"device_id"`
}

// syncGeneratedTranscriptIn is the metadata of a generated transcript (S9), or
// its tombstone. The key is id. Language and model may be empty but never null.
// Platform is optional: omitted or null means unknown.
type syncGeneratedTranscriptIn struct {
	ID        *string `json:"id"`
	FeedURL   *string `json:"feed_url"`
	GUID      *string `json:"guid"`
	Language  *string `json:"language"`
	Model     *string `json:"model"`
	Size      *int64  `json:"size"`
	SHA256    *string `json:"sha256"`
	CreatedAt *int64  `json:"created_at"`
	Removed   *bool   `json:"removed"`
	UpdatedAt *int64  `json:"updated_at"`
	DeviceID  *string `json:"device_id"`
	Platform  *string `json:"platform"`
}

// syncFolderIn is a folder (D24), or its tombstone. The key is id.
type syncFolderIn struct {
	ID        *string `json:"id"`
	Name      *string `json:"name"`
	Colour    *string `json:"colour"`
	Icon      *string `json:"icon"`
	Position  *int64  `json:"position"`
	Removed   *bool   `json:"removed"`
	UpdatedAt *int64  `json:"updated_at"`
	DeviceID  *string `json:"device_id"`
}

// syncPodcastFolderIn is the folder a podcast is in (D24). The key is feed_url;
// a folder_id that is null or omitted means no folder.
type syncPodcastFolderIn struct {
	FeedURL   *string `json:"feed_url"`
	FolderID  *string `json:"folder_id"`
	UpdatedAt *int64  `json:"updated_at"`
	DeviceID  *string `json:"device_id"`
}

// syncEpisodeSortIn is the episode order of a podcast (D45), its own item with
// its own stamp. The key is feed_url; a sort that is null or omitted means the
// podcast follows the default order.
type syncEpisodeSortIn struct {
	FeedURL   *string `json:"feed_url"`
	Sort      *string `json:"sort"`
	UpdatedAt *int64  `json:"updated_at"`
	DeviceID  *string `json:"device_id"`
}

// syncRadioFavouriteIn is a favourite radio station with a snapshot of it (live
// radio, D52), or its tombstone. The key is station_id; favicon and
// country_code may be null or omitted (unknown).
type syncRadioFavouriteIn struct {
	StationID   *string  `json:"station_id"`
	Name        *string  `json:"name"`
	StreamURL   *string  `json:"stream_url"`
	Favicon     *string  `json:"favicon"`
	CountryCode *string  `json:"country_code"`
	Languages   []string `json:"languages"`
	HLS         *bool    `json:"hls"`
	Position    *int64   `json:"position"`
	Removed     *bool    `json:"removed"`
	UpdatedAt   *int64   `json:"updated_at"`
	DeviceID    *string  `json:"device_id"`
}

// optionalJSON is a JSON value that may be an explicit null (a podcast's speed,
// the last_station setting): Present tells the key was there, Raw is its text
// ("null" for null).
type optionalJSON struct {
	Present bool
	Raw     json.RawMessage
}

func (*optionalJSON) keepsNull() {}

func (o *optionalJSON) UnmarshalJSON(b []byte) error {
	o.Present, o.Raw = true, append(json.RawMessage(nil), b...)
	return nil
}

// ---- response ----

type syncResponse struct {
	Cursor     string `json:"cursor"`
	ServerTime int64  `json:"server_time"`
	More       bool   `json:"more"`
	// Capabilities lists what this server stores beyond the original kinds, so
	// an app can tell it from an older server (which omits the key) before it
	// relies on it: episode_sort is the podcast_settings order and the
	// default_episode_sort setting, radio_favourite the favourite stations,
	// last_station the last_station setting.
	Capabilities []string        `json:"capabilities"`
	Changes      syncChangesJSON `json:"changes"`
}

type syncChangesJSON struct {
	Subscriptions []syncSubscriptionOut `json:"subscriptions"`
	EpisodeStates []syncEpisodeStateOut `json:"episode_states"`
	Queue         *syncQueueOut         `json:"queue"`
	Settings      []syncSettingOut      `json:"settings"`

	PodcastSettings []syncPodcastSettingsOut `json:"podcast_settings"`
	History         []syncHistoryOut         `json:"history"`
	ListeningStats  []syncListeningStatOut   `json:"listening_stats"`
	EpisodeArchive  []syncEpisodeArchiveOut  `json:"episode_archive"`
	SmartList       []syncSmartListOut       `json:"smart_list"`
	Bookmark        []syncBookmarkOut        `json:"bookmark"`
	Folder          []syncFolderOut          `json:"folder"`
	PodcastFolder   []syncPodcastFolderOut   `json:"podcast_folder"`

	GeneratedTranscript []syncGeneratedTranscriptOut `json:"generated_transcript"`
	// EpisodeSort comes last, after the kinds of the first versions.
	EpisodeSort []syncEpisodeSortOut `json:"episode_sort"`
	// RadioFavourite comes after it, for the same reason.
	RadioFavourite []syncRadioFavouriteOut `json:"radio_favourite"`
}

type syncSubscriptionOut struct {
	FeedURL   string `json:"feed_url"`
	Title     string `json:"title"`
	AddedAt   int64  `json:"added_at"`
	Removed   bool   `json:"removed"`
	UpdatedAt int64  `json:"updated_at"`
	DeviceID  string `json:"device_id"`
}

type syncEpisodeStateOut struct {
	FeedURL    string `json:"feed_url"`
	GUID       string `json:"guid"`
	PositionMS int64  `json:"position_ms"`
	Played     bool   `json:"played"`
	PlayedAt   *int64 `json:"played_at"`
	UpdatedAt  int64  `json:"updated_at"`
	DeviceID   string `json:"device_id"`
}

type syncQueueEntryOut struct {
	FeedURL string `json:"feed_url"`
	GUID    string `json:"guid"`
}

type syncQueueOut struct {
	Items     []syncQueueEntryOut `json:"items"`
	UpdatedAt int64               `json:"updated_at"`
	DeviceID  string              `json:"device_id"`
}

type syncSettingOut struct {
	Name      string          `json:"key"`
	Value     json.RawMessage `json:"value"`
	UpdatedAt int64           `json:"updated_at"`
	DeviceID  string          `json:"device_id"`
}

type syncPodcastSettingsOut struct {
	FeedURL             string   `json:"feed_url"`
	Speed               *float64 `json:"speed"`
	SkipIntroSeconds    int      `json:"skip_intro_seconds"`
	SkipOutroSeconds    int      `json:"skip_outro_seconds"`
	TrimLevel           *string  `json:"trim_level"`
	VoiceBoost          *bool    `json:"voice_boost"`
	SkipSponsorChapters *bool    `json:"skip_sponsor_chapters"`
	AutoTranscribe      *string  `json:"auto_transcribe"`
	UpdatedAt           int64    `json:"updated_at"`
	DeviceID            string   `json:"device_id"`
}

type syncHistoryOut struct {
	FeedURL      string `json:"feed_url"`
	GUID         string `json:"guid"`
	ListenedAt   int64  `json:"listened_at"`
	EpisodeTitle string `json:"episode_title"`
	PodcastTitle string `json:"podcast_title"`
	ImageURL     string `json:"image_url"`
	EnclosureURL string `json:"enclosure_url"`
	DurationMS   int64  `json:"duration_ms"`
	PublishedAt  *int64 `json:"published_at"`
	Removed      bool   `json:"removed"`
	UpdatedAt    int64  `json:"updated_at"`
	DeviceID     string `json:"device_id"`
}

type syncListeningStatOut struct {
	Day          string `json:"day"`
	FeedURL      string `json:"feed_url"`
	DeviceID     string `json:"device_id"`
	ListenedMS   int64  `json:"listened_ms"`
	SpeedSavedMS int64  `json:"speed_saved_ms"`
	SkipSavedMS  int64  `json:"skip_saved_ms"`
	TrimSavedMS  int64  `json:"trim_saved_ms"`
	UpdatedAt    int64  `json:"updated_at"`
}

type syncEpisodeArchiveOut struct {
	FeedURL   string `json:"feed_url"`
	GUID      string `json:"guid"`
	Archived  bool   `json:"archived"`
	UpdatedAt int64  `json:"updated_at"`
	DeviceID  string `json:"device_id"`
}

type syncSmartListOut struct {
	ID         string          `json:"id"`
	Name       string          `json:"name"`
	Colour     string          `json:"colour"`
	Definition json.RawMessage `json:"definition"`
	Removed    bool            `json:"removed"`
	UpdatedAt  int64           `json:"updated_at"`
	DeviceID   string          `json:"device_id"`
}

type syncBookmarkOut struct {
	ID         string `json:"id"`
	FeedURL    string `json:"feed_url"`
	GUID       string `json:"guid"`
	PositionMS int64  `json:"position_ms"`
	Note       string `json:"note"`
	CreatedAt  int64  `json:"created_at"`
	Removed    bool   `json:"removed"`
	UpdatedAt  int64  `json:"updated_at"`
	DeviceID   string `json:"device_id"`
}

type syncGeneratedTranscriptOut struct {
	ID        string  `json:"id"`
	FeedURL   string  `json:"feed_url"`
	GUID      string  `json:"guid"`
	Language  string  `json:"language"`
	Model     string  `json:"model"`
	Size      int64   `json:"size"`
	SHA256    string  `json:"sha256"`
	CreatedAt int64   `json:"created_at"`
	Removed   bool    `json:"removed"`
	UpdatedAt int64   `json:"updated_at"`
	DeviceID  string  `json:"device_id"`
	Platform  *string `json:"platform"`
}

type syncFolderOut struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Colour    string `json:"colour"`
	Icon      string `json:"icon"`
	Position  int64  `json:"position"`
	Removed   bool   `json:"removed"`
	UpdatedAt int64  `json:"updated_at"`
	DeviceID  string `json:"device_id"`
}

type syncPodcastFolderOut struct {
	FeedURL   string  `json:"feed_url"`
	FolderID  *string `json:"folder_id"`
	UpdatedAt int64   `json:"updated_at"`
	DeviceID  string  `json:"device_id"`
}

type syncEpisodeSortOut struct {
	FeedURL   string  `json:"feed_url"`
	Sort      *string `json:"sort"`
	UpdatedAt int64   `json:"updated_at"`
	DeviceID  string  `json:"device_id"`
}

type syncRadioFavouriteOut struct {
	StationID   string   `json:"station_id"`
	Name        string   `json:"name"`
	StreamURL   string   `json:"stream_url"`
	Favicon     *string  `json:"favicon"`
	CountryCode *string  `json:"country_code"`
	Languages   []string `json:"languages"`
	HLS         bool     `json:"hls"`
	Position    int64    `json:"position"`
	Removed     bool     `json:"removed"`
	UpdatedAt   int64    `json:"updated_at"`
	DeviceID    string   `json:"device_id"`
}

// ---- handler ----

func (a *accounts) sync(w http.ResponseWriter, r *http.Request, s store.Session) {
	var req syncRequest
	if !decodeBodyLimit(w, r, &req, maxSyncBody) {
		return
	}
	var in store.SyncChanges
	if req.Changes != nil {
		var msg string
		if in, msg = validateSyncChanges(req.Changes); msg != "" {
			badRequest(w, msg)
			return
		}
	}
	var cursor int64
	if req.Cursor != nil {
		var ok bool
		if cursor, ok = parseCursor(*req.Cursor); !ok {
			writeInvalidCursor(w)
			return
		}
	}
	now := a.cfg.now()
	res, err := a.cfg.store.Sync(r.Context(), store.SyncParams{
		UserID: s.UserID, Cursor: cursor, Changes: in, Now: now, Limit: store.SyncPageSize,
	})
	switch {
	case errors.Is(err, store.ErrInvalidCursor):
		writeInvalidCursor(w)
	case errors.Is(err, store.ErrNotFound): // the account was deleted meanwhile
		writeError(w, http.StatusUnauthorized, "unauthorized", "missing or invalid access token")
	case err != nil:
		a.internal(w, r, "sync")
	default:
		a.deleteStaleBlobs(r, s.UserID, res.StaleBlobs)
		writeNoStore(w, http.StatusOK, toSyncResponse(res, now.UnixMilli(), a.cfg.logger))
	}
}

func writeInvalidCursor(w http.ResponseWriter) {
	writeError(w, http.StatusBadRequest, "invalid_cursor", "cursor is not valid, sync again from the start")
}

// parseCursor accepts exactly what the server issues: the decimal form of a
// non-negative int64 (digits only, no sign, no leading zeros).
func parseCursor(s string) (int64, bool) {
	if s == "" || len(s) > 19 || (len(s) > 1 && s[0] == '0') {
		return 0, false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return 0, false
		}
	}
	n, err := strconv.ParseInt(s, 10, 64)
	return n, err == nil
}

func toSyncResponse(res store.SyncResult, serverTime int64, logger *slog.Logger) syncResponse {
	out := syncResponse{
		Cursor: strconv.FormatInt(res.Cursor, 10), ServerTime: serverTime, More: res.More,
		Capabilities: []string{"episode_sort", "radio_favourite", "last_station"},
		Changes: syncChangesJSON{
			Subscriptions: []syncSubscriptionOut{}, EpisodeStates: []syncEpisodeStateOut{}, Settings: []syncSettingOut{},
			PodcastSettings: []syncPodcastSettingsOut{}, History: []syncHistoryOut{}, ListeningStats: []syncListeningStatOut{}, EpisodeArchive: []syncEpisodeArchiveOut{}, SmartList: []syncSmartListOut{}, Bookmark: []syncBookmarkOut{}, Folder: []syncFolderOut{}, PodcastFolder: []syncPodcastFolderOut{}, EpisodeSort: []syncEpisodeSortOut{}, RadioFavourite: []syncRadioFavouriteOut{}, GeneratedTranscript: []syncGeneratedTranscriptOut{},
		},
	}
	for _, c := range res.Changes {
		switch {
		case c.Subscription != nil:
			x := c.Subscription
			out.Changes.Subscriptions = append(out.Changes.Subscriptions, syncSubscriptionOut{
				FeedURL: x.FeedURL, Title: x.Title, AddedAt: x.AddedAt, Removed: x.Removed, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.EpisodeState != nil:
			x := c.EpisodeState
			out.Changes.EpisodeStates = append(out.Changes.EpisodeStates, syncEpisodeStateOut{
				FeedURL: x.FeedURL, GUID: x.GUID, PositionMS: x.PositionMS, Played: x.Played, PlayedAt: x.PlayedAt, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.Queue != nil:
			q := &syncQueueOut{Items: make([]syncQueueEntryOut, len(c.Queue.Items)), UpdatedAt: c.Queue.UpdatedAt, DeviceID: c.Queue.DeviceID}
			for i, it := range c.Queue.Items {
				q.Items[i] = syncQueueEntryOut(it)
			}
			out.Changes.Queue = q
		case c.Setting != nil:
			x := c.Setting
			out.Changes.Settings = append(out.Changes.Settings, syncSettingOut{Name: x.Key, Value: x.Value, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.PodcastSettings != nil:
			x := c.PodcastSettings
			o := syncPodcastSettingsOut{FeedURL: x.FeedURL, SkipIntroSeconds: x.SkipIntroSeconds, SkipOutroSeconds: x.SkipOutroSeconds, TrimLevel: x.TrimLevel, VoiceBoost: x.VoiceBoost, SkipSponsorChapters: x.SkipSponsorChapters, AutoTranscribe: x.AutoTranscribe, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID}
			if x.SpeedTenths != nil {
				v := float64(*x.SpeedTenths) / 10
				o.Speed = &v
			}
			out.Changes.PodcastSettings = append(out.Changes.PodcastSettings, o)
		case c.History != nil:
			x := c.History
			out.Changes.History = append(out.Changes.History, syncHistoryOut{
				FeedURL: x.FeedURL, GUID: x.GUID, ListenedAt: x.ListenedAt, EpisodeTitle: x.EpisodeTitle, PodcastTitle: x.PodcastTitle,
				ImageURL: x.ImageURL, EnclosureURL: x.EnclosureURL, DurationMS: x.DurationMS, PublishedAt: x.PublishedAt,
				Removed: x.Removed, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.ListeningStat != nil:
			x := c.ListeningStat
			out.Changes.ListeningStats = append(out.Changes.ListeningStats, syncListeningStatOut{
				Day: x.Day, FeedURL: x.FeedURL, DeviceID: x.DeviceID, ListenedMS: x.ListenedMS, SpeedSavedMS: x.SpeedSavedMS,
				SkipSavedMS: x.SkipSavedMS, TrimSavedMS: x.TrimSavedMS, UpdatedAt: x.UpdatedAt})
		case c.EpisodeArchive != nil:
			x := c.EpisodeArchive
			out.Changes.EpisodeArchive = append(out.Changes.EpisodeArchive, syncEpisodeArchiveOut{
				FeedURL: x.FeedURL, GUID: x.GUID, Archived: x.Archived, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.SmartList != nil:
			x := c.SmartList
			out.Changes.SmartList = append(out.Changes.SmartList, syncSmartListOut{
				ID: x.ID, Name: x.Name, Colour: x.Colour, Definition: canonicalSmartListDefinition(x.Definition, logger), Removed: x.Removed,
				UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.Bookmark != nil:
			x := c.Bookmark
			out.Changes.Bookmark = append(out.Changes.Bookmark, syncBookmarkOut{
				ID: x.ID, FeedURL: x.FeedURL, GUID: x.GUID, PositionMS: x.PositionMS, Note: x.Note, CreatedAt: x.CreatedAt,
				Removed: x.Removed, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.Folder != nil:
			x := c.Folder
			out.Changes.Folder = append(out.Changes.Folder, syncFolderOut{
				ID: x.ID, Name: x.Name, Colour: x.Colour, Icon: x.Icon, Position: x.Position, Removed: x.Removed, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.PodcastFolder != nil:
			x := c.PodcastFolder
			out.Changes.PodcastFolder = append(out.Changes.PodcastFolder, syncPodcastFolderOut{
				FeedURL: x.FeedURL, FolderID: x.FolderID, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.EpisodeSort != nil:
			x := c.EpisodeSort
			out.Changes.EpisodeSort = append(out.Changes.EpisodeSort, syncEpisodeSortOut{
				FeedURL: x.FeedURL, Sort: x.Sort, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.RadioFavourite != nil:
			x := c.RadioFavourite
			out.Changes.RadioFavourite = append(out.Changes.RadioFavourite, syncRadioFavouriteOut{
				StationID: x.StationID, Name: x.Name, StreamURL: x.StreamURL, Favicon: x.Favicon, CountryCode: x.CountryCode, Languages: x.Languages,
				HLS: x.HLS, Position: x.Position, Removed: x.Removed, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID})
		case c.GeneratedTranscript != nil:
			x := c.GeneratedTranscript
			out.Changes.GeneratedTranscript = append(out.Changes.GeneratedTranscript, syncGeneratedTranscriptOut{
				ID: x.ID, FeedURL: x.FeedURL, GUID: x.GUID, Language: x.Language, Model: x.Model, Size: x.Size, SHA256: x.SHA256,
				CreatedAt: x.CreatedAt, Removed: x.Removed, UpdatedAt: x.UpdatedAt, DeviceID: x.DeviceID, Platform: x.Platform})
		}
	}
	return out
}

// ---- validation ----
//
// Messages name the field by position and never repeat a value from the
// request: they are sent to the client, and the values (feed URLs especially)
// can be private.

func validateSyncChanges(c *syncChanges) (store.SyncChanges, string) {
	var out store.SyncChanges
	total := len(c.Subscriptions) + len(c.EpisodeStates) + len(c.Settings) + len(c.PodcastSettings) + len(c.History) + len(c.ListeningStats) + len(c.EpisodeArchive) + len(c.SmartList) + len(c.Bookmark) + len(c.Folder) + len(c.PodcastFolder) + len(c.EpisodeSort) + len(c.RadioFavourite) + len(c.GeneratedTranscript)
	if c.Queue != nil {
		total++
	}
	if total > maxSyncItems {
		return out, fmt.Sprintf("a request carries at most %d items", maxSyncItems)
	}
	for i, s := range c.Subscriptions {
		at := fmt.Sprintf("changes.subscriptions[%d]", i)
		if s.FeedURL == nil || s.Title == nil || s.AddedAt == nil || s.Removed == nil || s.UpdatedAt == nil || s.DeviceID == nil {
			return out, at + " needs feed_url, title, added_at, removed, updated_at and device_id"
		}
		if !validFeedURL(*s.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if !validTitle(*s.Title) {
			return out, at + ".title must be at most 512 characters without NUL"
		}
		if *s.AddedAt < 0 || *s.UpdatedAt < 0 {
			return out, at + " times must not be negative"
		}
		if !validDeviceID(*s.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		out.Subscriptions = append(out.Subscriptions, store.SyncSubscription{
			FeedURL: *s.FeedURL, Title: *s.Title, AddedAt: *s.AddedAt, Removed: *s.Removed,
			SyncStamp: store.SyncStamp{UpdatedAt: *s.UpdatedAt, DeviceID: *s.DeviceID}})
	}
	for i, e := range c.EpisodeStates {
		at := fmt.Sprintf("changes.episode_states[%d]", i)
		if e.FeedURL == nil || e.GUID == nil || e.PositionMS == nil || e.Played == nil || e.UpdatedAt == nil || e.DeviceID == nil {
			return out, at + " needs feed_url, guid, position_ms, played, updated_at and device_id"
		}
		if !validFeedURL(*e.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if !validGUID(*e.GUID) {
			return out, at + ".guid must be 1 to 1024 bytes without NUL"
		}
		if len(*e.FeedURL)+len(*e.GUID) > maxEpisodeKeyBytes {
			return out, at + ": feed_url and guid together must be at most 2500 bytes"
		}
		if *e.PositionMS < 0 {
			return out, at + ".position_ms must not be negative"
		}
		if *e.UpdatedAt < 0 || (e.PlayedAt != nil && *e.PlayedAt < 0) {
			return out, at + " times must not be negative"
		}
		if !validDeviceID(*e.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		if guidHasUserInfo(*e.GUID) {
			continue // never stored (S8 of build 22): see guidHasUserInfo
		}
		out.EpisodeStates = append(out.EpisodeStates, store.SyncEpisodeState{
			FeedURL: *e.FeedURL, GUID: *e.GUID, PositionMS: *e.PositionMS, Played: *e.Played, PlayedAt: e.PlayedAt,
			SyncStamp: store.SyncStamp{UpdatedAt: *e.UpdatedAt, DeviceID: *e.DeviceID}})
	}
	if q := c.Queue; q != nil {
		const at = "changes.queue"
		if q.Items == nil || q.UpdatedAt == nil || q.DeviceID == nil {
			return out, at + " needs items, updated_at and device_id"
		}
		if len(*q.Items) > maxQueueEntries {
			return out, at + ".items has at most 500 entries"
		}
		if *q.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*q.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		items := make([]store.SyncQueueEntry, 0, len(*q.Items))
		for i, it := range *q.Items {
			if it.FeedURL == nil || it.GUID == nil || !validFeedURL(*it.FeedURL) || !validGUID(*it.GUID) {
				return out, fmt.Sprintf("%s.items[%d] needs an http or https feed_url and a guid within the limits", at, i)
			}
			if guidHasUserInfo(*it.GUID) {
				continue // dropped from the stored list (S8 of build 22): see guidHasUserInfo
			}
			items = append(items, store.SyncQueueEntry{FeedURL: *it.FeedURL, GUID: *it.GUID})
		}
		out.Queue = &store.SyncQueue{Items: items, SyncStamp: store.SyncStamp{UpdatedAt: *q.UpdatedAt, DeviceID: *q.DeviceID}}
	}
	for i, s := range c.Settings {
		at := fmt.Sprintf("changes.settings[%d]", i)
		if s.Name == nil || !s.Value.Present || s.UpdatedAt == nil || s.DeviceID == nil {
			return out, at + " needs key, value, updated_at and device_id"
		}
		value, res := canonicalSetting(*s.Name, s.Value.Raw)
		// Of the known keys only last_station may be null (nothing played
		// last); for the others a null is as good as an omitted value. An
		// unknown key may allow null, so its value is not judged.
		if res != settingUnknown && *s.Name != lastStationSetting && string(bytes.TrimSpace(s.Value.Raw)) == "null" {
			return out, at + " needs key, value, updated_at and device_id"
		}
		if res == settingInvalid {
			return out, at + ": unknown key or a value that is not valid for it"
		}
		if *s.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*s.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		if res == settingUnknown {
			// A key from a newer app: skipped, not stored and not echoed; the
			// rest of the push is applied. It was counted in the item limit.
			continue
		}
		out.Settings = append(out.Settings, store.SyncSetting{
			Key: *s.Name, Value: value, SyncStamp: store.SyncStamp{UpdatedAt: *s.UpdatedAt, DeviceID: *s.DeviceID}})
	}
	for i, p := range c.PodcastSettings {
		at := fmt.Sprintf("changes.podcast_settings[%d]", i)
		if p.FeedURL == nil || !p.Speed.Present || p.SkipIntroSeconds == nil || p.SkipOutroSeconds == nil || p.UpdatedAt == nil || p.DeviceID == nil {
			return out, at + " needs feed_url, speed, skip_intro_seconds, skip_outro_seconds, updated_at and device_id"
		}
		if !validFeedURL(*p.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		tenths, ok := podcastSpeedTenths(p.Speed.Raw)
		if !ok {
			return out, at + ".speed must be null or a number from 0.5 to 3.0 in steps of 0.1"
		}
		intro, ok := skipSeconds(p.SkipIntroSeconds)
		if !ok {
			return out, at + ".skip_intro_seconds must be a multiple of 5 from 0 to 180"
		}
		outro, ok := skipSeconds(p.SkipOutroSeconds)
		if !ok {
			return out, at + ".skip_outro_seconds must be a multiple of 5 from 0 to 180"
		}
		if p.TrimLevel != nil && !validTrimLevel(*p.TrimLevel) {
			return out, at + ".trim_level must be null, off, light, medium or strong"
		}
		if p.AutoTranscribe != nil && !validAutoTranscribe(*p.AutoTranscribe) {
			return out, at + ".auto_transcribe must be null, always or never"
		}
		if *p.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*p.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		out.PodcastSettings = append(out.PodcastSettings, store.SyncPodcastSettings{
			FeedURL: *p.FeedURL, SpeedTenths: tenths, SkipIntroSeconds: intro, SkipOutroSeconds: outro,
			TrimLevel: p.TrimLevel, VoiceBoost: p.VoiceBoost, SkipSponsorChapters: p.SkipSponsorChapters,
			AutoTranscribe: p.AutoTranscribe,
			SyncStamp:      store.SyncStamp{UpdatedAt: *p.UpdatedAt, DeviceID: *p.DeviceID}})
	}
	for i, h := range c.History {
		at := fmt.Sprintf("changes.history[%d]", i)
		if h.FeedURL == nil || h.GUID == nil || h.ListenedAt == nil || h.EpisodeTitle == nil || h.PodcastTitle == nil || h.ImageURL == nil ||
			h.EnclosureURL == nil || h.DurationMS == nil || h.Removed == nil || h.UpdatedAt == nil || h.DeviceID == nil {
			return out, at + " needs feed_url, guid, listened_at, episode_title, podcast_title, image_url, enclosure_url, duration_ms, removed, updated_at and device_id"
		}
		if !validHistoryURL(*h.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if !validGUID(*h.GUID) {
			return out, at + ".guid must be 1 to 1024 bytes without NUL"
		}
		if len(*h.FeedURL)+len(*h.GUID) > maxEpisodeKeyBytes {
			return out, at + ": feed_url and guid together must be at most 2500 bytes"
		}
		if !validHistoryURL(*h.EnclosureURL) {
			return out, at + ".enclosure_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if *h.ImageURL != "" && !validHistoryURL(*h.ImageURL) {
			return out, at + ".image_url must be empty or an http or https URL without credentials of at most 2048 bytes"
		}
		if !validTitle(*h.EpisodeTitle) || !validTitle(*h.PodcastTitle) {
			return out, at + ": episode_title and podcast_title must be at most 512 characters without NUL"
		}
		if *h.ListenedAt < 0 || *h.DurationMS < 0 || (h.PublishedAt != nil && *h.PublishedAt < 0) || *h.UpdatedAt < 0 {
			return out, at + " times and duration_ms must not be negative"
		}
		if !validDeviceID(*h.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		if guidHasUserInfo(*h.GUID) {
			continue // never stored (S8 of build 22): see guidHasUserInfo
		}
		out.History = append(out.History, store.SyncHistory{
			FeedURL: *h.FeedURL, GUID: *h.GUID, ListenedAt: *h.ListenedAt, EpisodeTitle: *h.EpisodeTitle, PodcastTitle: *h.PodcastTitle,
			ImageURL: *h.ImageURL, EnclosureURL: *h.EnclosureURL, DurationMS: *h.DurationMS, PublishedAt: h.PublishedAt, Removed: *h.Removed,
			SyncStamp: store.SyncStamp{UpdatedAt: *h.UpdatedAt, DeviceID: *h.DeviceID}})
	}
	for i, l := range c.ListeningStats {
		at := fmt.Sprintf("changes.listening_stats[%d]", i)
		if l.Day == nil || l.FeedURL == nil || l.DeviceID == nil || l.ListenedMS == nil || l.SpeedSavedMS == nil || l.SkipSavedMS == nil || l.UpdatedAt == nil {
			return out, at + " needs day, feed_url, device_id, listened_ms, speed_saved_ms, skip_saved_ms and updated_at"
		}
		if !validStatDay(*l.Day) {
			return out, at + ".day must be a calendar date YYYY-MM-DD from 2000-01-01 to 9999-12-31"
		}
		if !validHistoryURL(*l.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if !validDeviceID(*l.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		// The key (feed_url 2048 + day 10 + device_id 64 characters of at most 4
		// bytes) is at most 2314 bytes: it always fits the btree row.
		var trim int64 // trim_saved_ms is optional: missing means 0
		if l.TrimSavedMS != nil {
			trim = *l.TrimSavedMS
		}
		for _, n := range []int64{*l.ListenedMS, *l.SpeedSavedMS, *l.SkipSavedMS} {
			if n < 0 || n > maxStatCounter {
				return out, at + ": listened_ms, speed_saved_ms and skip_saved_ms must be integers from 0 to 9007199254740991"
			}
		}
		if trim < 0 || trim > maxStatCounter {
			return out, at + ".trim_saved_ms must be an integer from 0 to 9007199254740991"
		}
		if *l.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		out.ListeningStats = append(out.ListeningStats, store.SyncListeningStat{
			Day: *l.Day, FeedURL: *l.FeedURL, ListenedMS: *l.ListenedMS, SpeedSavedMS: *l.SpeedSavedMS, SkipSavedMS: *l.SkipSavedMS, TrimSavedMS: trim,
			SyncStamp: store.SyncStamp{UpdatedAt: *l.UpdatedAt, DeviceID: *l.DeviceID}})
	}
	for i, a := range c.EpisodeArchive {
		at := fmt.Sprintf("changes.episode_archive[%d]", i)
		if a.FeedURL == nil || a.GUID == nil || a.Archived == nil || a.UpdatedAt == nil || a.DeviceID == nil {
			return out, at + " needs feed_url, guid, archived, updated_at and device_id"
		}
		if !validFeedURL(*a.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if !validGUID(*a.GUID) {
			return out, at + ".guid must be 1 to 1024 bytes without NUL"
		}
		if len(*a.FeedURL)+len(*a.GUID) > maxEpisodeKeyBytes {
			return out, at + ": feed_url and guid together must be at most 2500 bytes"
		}
		if *a.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*a.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		if guidHasUserInfo(*a.GUID) {
			continue // never stored (S8 of build 22): see guidHasUserInfo
		}
		out.EpisodeArchive = append(out.EpisodeArchive, store.SyncEpisodeArchive{
			FeedURL: *a.FeedURL, GUID: *a.GUID, Archived: *a.Archived,
			SyncStamp: store.SyncStamp{UpdatedAt: *a.UpdatedAt, DeviceID: *a.DeviceID}})
	}
	for i, l := range c.SmartList {
		at := fmt.Sprintf("changes.smart_list[%d]", i)
		if l.ID == nil || l.Name == nil || l.Colour == nil || l.Definition == nil || l.Removed == nil || l.UpdatedAt == nil || l.DeviceID == nil {
			return out, at + " needs id, name, colour, definition, removed, updated_at and device_id"
		}
		if !validSmartListID(*l.ID) {
			return out, at + ".id must be a UUID in lower-case canonical form"
		}
		if !validSmartListName(*l.Name) {
			return out, at + ".name must be 1 to 80 characters without control characters"
		}
		if !smartListColours[*l.Colour] {
			return out, at + ".colour must be one of mist, sky, sage, sand, rose, violet"
		}
		def, ok := parseSmartListDefinition(l.Definition)
		if !ok {
			return out, at + ".definition must be an object with exactly the known keys, each within its limits, of at most 65536 bytes"
		}
		if *l.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*l.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		out.SmartList = append(out.SmartList, store.SyncSmartList{
			ID: *l.ID, Name: *l.Name, Colour: *l.Colour, Definition: def, Removed: *l.Removed,
			SyncStamp: store.SyncStamp{UpdatedAt: *l.UpdatedAt, DeviceID: *l.DeviceID}})
	}
	for i, b := range c.Bookmark {
		at := fmt.Sprintf("changes.bookmark[%d]", i)
		if b.ID == nil || b.FeedURL == nil || b.GUID == nil || b.PositionMS == nil || b.Note == nil || b.CreatedAt == nil || b.Removed == nil || b.UpdatedAt == nil || b.DeviceID == nil {
			return out, at + " needs id, feed_url, guid, position_ms, note, created_at, removed, updated_at and device_id"
		}
		if !validSmartListID(*b.ID) {
			return out, at + ".id must be a UUID in lower-case canonical form"
		}
		if !validFeedURL(*b.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if !validGUID(*b.GUID) {
			return out, at + ".guid must be 1 to 1024 bytes without NUL"
		}
		if len(*b.FeedURL)+len(*b.GUID) > maxEpisodeKeyBytes {
			return out, at + ": feed_url and guid together must be at most 2500 bytes"
		}
		if *b.PositionMS < 0 || *b.PositionMS > maxStatCounter {
			return out, at + ".position_ms must be an integer from 0 to 9007199254740991"
		}
		if !validBookmarkNote(*b.Note) {
			return out, at + ".note must be at most 1000 characters without control characters other than line feed, carriage return and tab"
		}
		if *b.CreatedAt < 0 || *b.UpdatedAt < 0 {
			return out, at + " times must not be negative"
		}
		if !validDeviceID(*b.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		if guidHasUserInfo(*b.GUID) {
			continue // never stored (S8 of build 22): see guidHasUserInfo
		}
		out.Bookmark = append(out.Bookmark, store.SyncBookmark{
			ID: *b.ID, FeedURL: *b.FeedURL, GUID: *b.GUID, PositionMS: *b.PositionMS, Note: *b.Note, CreatedAt: *b.CreatedAt, Removed: *b.Removed,
			SyncStamp: store.SyncStamp{UpdatedAt: *b.UpdatedAt, DeviceID: *b.DeviceID}})
	}
	for i, f := range c.Folder {
		at := fmt.Sprintf("changes.folder[%d]", i)
		if f.ID == nil || f.Name == nil || f.Colour == nil || f.Icon == nil || f.Position == nil || f.Removed == nil || f.UpdatedAt == nil || f.DeviceID == nil {
			return out, at + " needs id, name, colour, icon, position, removed, updated_at and device_id"
		}
		if !validSmartListID(*f.ID) {
			return out, at + ".id must be a UUID in lower-case canonical form"
		}
		if !validFolderName(*f.Name) {
			return out, at + ".name must be 1 to 40 characters without control characters"
		}
		if !smartListColours[*f.Colour] {
			return out, at + ".colour must be one of mist, sky, sage, sand, rose, violet"
		}
		if !folderIcons[*f.Icon] {
			return out, at + ".icon must be one of folder, star, heart, news, tech, sports, music, kids, learn, comedy"
		}
		if *f.Position < 0 || *f.Position > maxStatCounter {
			return out, at + ".position must be an integer from 0 to 9007199254740991"
		}
		if *f.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*f.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		out.Folder = append(out.Folder, store.SyncFolder{
			ID: *f.ID, Name: *f.Name, Colour: *f.Colour, Icon: *f.Icon, Position: *f.Position, Removed: *f.Removed,
			SyncStamp: store.SyncStamp{UpdatedAt: *f.UpdatedAt, DeviceID: *f.DeviceID}})
	}
	for i, f := range c.PodcastFolder {
		at := fmt.Sprintf("changes.podcast_folder[%d]", i)
		if f.FeedURL == nil || f.UpdatedAt == nil || f.DeviceID == nil {
			return out, at + " needs feed_url, updated_at and device_id"
		}
		if !validFeedURL(*f.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if f.FolderID != nil && !validSmartListID(*f.FolderID) {
			return out, at + ".folder_id must be null or a UUID in lower-case canonical form"
		}
		if *f.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*f.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		out.PodcastFolder = append(out.PodcastFolder, store.SyncPodcastFolder{
			FeedURL: *f.FeedURL, FolderID: f.FolderID,
			SyncStamp: store.SyncStamp{UpdatedAt: *f.UpdatedAt, DeviceID: *f.DeviceID}})
	}
	for i, e := range c.EpisodeSort {
		at := fmt.Sprintf("changes.episode_sort[%d]", i)
		if e.FeedURL == nil || e.UpdatedAt == nil || e.DeviceID == nil {
			return out, at + " needs feed_url, updated_at and device_id"
		}
		if !validFeedURL(*e.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if e.Sort != nil && !validEpisodeSort(*e.Sort) {
			return out, at + ".sort must be null, newest, oldest, longest or shortest"
		}
		if *e.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*e.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		out.EpisodeSort = append(out.EpisodeSort, store.SyncEpisodeSort{
			FeedURL: *e.FeedURL, Sort: e.Sort,
			SyncStamp: store.SyncStamp{UpdatedAt: *e.UpdatedAt, DeviceID: *e.DeviceID}})
	}
	for i, f := range c.RadioFavourite {
		at := fmt.Sprintf("changes.radio_favourite[%d]", i)
		if f.StationID == nil || f.Name == nil || f.StreamURL == nil || f.Languages == nil || f.HLS == nil || f.Position == nil ||
			f.Removed == nil || f.UpdatedAt == nil || f.DeviceID == nil {
			return out, at + " needs station_id, name, stream_url, languages, hls, position, removed, updated_at and device_id"
		}
		if !validRadioText(*f.StationID, maxFavouriteStationIDRunes) {
			return out, at + ".station_id must be 1 to 128 characters without control characters"
		}
		if !validRadioText(*f.Name, maxFavouriteNameRunes) {
			return out, at + ".name must be 1 to 200 characters without control characters"
		}
		if !validFeedURL(*f.StreamURL) {
			return out, at + ".stream_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if f.Favicon != nil && !validFeedURL(*f.Favicon) {
			return out, at + ".favicon must be null or an http or https URL without credentials of at most 2048 bytes"
		}
		if f.CountryCode != nil && !validCountryCode(*f.CountryCode) {
			return out, at + ".country_code must be null or two upper-case letters"
		}
		if len(f.Languages) > maxFavouriteLanguages {
			return out, fmt.Sprintf("%s.languages must have at most %d entries", at, maxFavouriteLanguages)
		}
		for _, l := range f.Languages {
			if !validRadioText(l, maxFavouriteLanguageRunes) {
				return out, at + ".languages entries must be 1 to 32 characters without control characters"
			}
		}
		if *f.Position < 0 || *f.Position > maxStatCounter {
			return out, at + ".position must be an integer from 0 to 9007199254740991"
		}
		if *f.UpdatedAt < 0 {
			return out, at + ".updated_at must not be negative"
		}
		if !validDeviceID(*f.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		out.RadioFavourite = append(out.RadioFavourite, store.SyncRadioFavourite{
			StationID: *f.StationID, Name: *f.Name, StreamURL: *f.StreamURL, Favicon: f.Favicon, CountryCode: f.CountryCode,
			Languages: f.Languages, HLS: *f.HLS, Position: *f.Position, Removed: *f.Removed,
			SyncStamp: store.SyncStamp{UpdatedAt: *f.UpdatedAt, DeviceID: *f.DeviceID}})
	}
	for i, g := range c.GeneratedTranscript {
		at := fmt.Sprintf("changes.generated_transcript[%d]", i)
		if g.ID == nil || g.FeedURL == nil || g.GUID == nil || g.Language == nil || g.Model == nil || g.Size == nil || g.SHA256 == nil ||
			g.CreatedAt == nil || g.Removed == nil || g.UpdatedAt == nil || g.DeviceID == nil {
			return out, at + " needs id, feed_url, guid, language, model, size, sha256, created_at, removed, updated_at and device_id"
		}
		if !validHex64(*g.ID) {
			return out, at + ".id must be 64 lower-case hexadecimal characters"
		}
		if !validFeedURL(*g.FeedURL) {
			return out, at + ".feed_url must be an http or https URL without credentials of at most 2048 bytes"
		}
		if !validGUID(*g.GUID) {
			return out, at + ".guid must be 1 to 1024 bytes without NUL"
		}
		if len(*g.FeedURL)+len(*g.GUID) > maxEpisodeKeyBytes {
			return out, at + ": feed_url and guid together must be at most 2500 bytes"
		}
		if !validShortText(*g.Language, maxTranscriptLanguageRunes) {
			return out, at + ".language must be at most 16 characters without control characters"
		}
		if !validShortText(*g.Model, maxTranscriptModelRunes) {
			return out, at + ".model must be at most 64 characters without control characters"
		}
		if *g.Size < 0 || *g.Size > maxTranscriptRawBytes {
			return out, at + ".size must be an integer from 0 to 5242880"
		}
		if !validHex64(*g.SHA256) {
			return out, at + ".sha256 must be 64 lower-case hexadecimal characters"
		}
		if g.Platform != nil && !validPlatform(*g.Platform) {
			return out, at + ".platform must be null, macos, ios, android, windows or linux"
		}
		if *g.CreatedAt < 0 || *g.UpdatedAt < 0 {
			return out, at + " times must not be negative"
		}
		if !validDeviceID(*g.DeviceID) {
			return out, at + ".device_id must be 1 to 64 characters without control characters"
		}
		if guidHasUserInfo(*g.GUID) {
			continue // never stored (S8 of build 22): see guidHasUserInfo
		}
		out.GeneratedTranscript = append(out.GeneratedTranscript, store.SyncGeneratedTranscript{
			ID: *g.ID, FeedURL: *g.FeedURL, GUID: *g.GUID, Language: *g.Language, Model: *g.Model, Size: *g.Size, SHA256: *g.SHA256,
			CreatedAt: *g.CreatedAt, Removed: *g.Removed, Platform: g.Platform,
			SyncStamp: store.SyncStamp{UpdatedAt: *g.UpdatedAt, DeviceID: *g.DeviceID}})
	}
	return out, ""
}

// validShortText is at most max characters (not bytes) of valid UTF-8 without
// control characters (NUL included); it may be empty.
func validShortText(s string, max int) bool {
	return utf8.RuneCountInString(s) <= max && utf8.ValidString(s) && strings.IndexFunc(s, unicode.IsControl) < 0
}

// validBookmarkNote is 0 to 1000 characters (not bytes) of valid UTF-8. The note
// is free text the user types, so line feed, carriage return and tab are
// allowed; every other control character (NUL included) is refused.
func validBookmarkNote(s string) bool {
	if utf8.RuneCountInString(s) > maxBookmarkNoteRunes || !utf8.ValidString(s) {
		return false
	}
	for _, r := range s {
		if unicode.IsControl(r) && r != '\n' && r != '\r' && r != '\t' {
			return false
		}
	}
	return true
}

// validStatDay accepts exactly YYYY-MM-DD with ASCII digits, a real calendar
// date (so 2026-02-30 is refused) from 2000-01-01 to 9999-12-31.
func validStatDay(s string) bool {
	if len(s) != 10 {
		return false
	}
	for i := 0; i < len(s); i++ {
		if i == 4 || i == 7 {
			if s[i] != '-' {
				return false
			}
		} else if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	d, err := time.Parse("2006-01-02", s)
	return err == nil && d.Year() >= 2000 && d.Format("2006-01-02") == s
}

// podcastSpeedTenths checks a podcast speed: null (nil result, ok) or an
// exact decimal from 0.5 to 3.0 in steps of 0.1; the result is in tenths.
func podcastSpeedTenths(raw json.RawMessage) (*int, bool) {
	if strings.TrimSpace(string(raw)) == "null" {
		return nil, true
	}
	r, ok := settingNumber(raw)
	if !ok {
		return nil, false
	}
	t := new(big.Rat).Mul(r, big.NewRat(10, 1))
	if !t.IsInt() || t.Num().Cmp(big.NewInt(5)) < 0 || t.Num().Cmp(big.NewInt(30)) > 0 {
		return nil, false
	}
	v := int(t.Num().Int64())
	return &v, true
}

// skipSeconds checks an intro or outro length: an exact integer multiple of 5
// from 0 to 180.
func skipSeconds(raw json.RawMessage) (int, bool) {
	r, ok := settingNumber(raw)
	if !ok || !r.IsInt() || r.Num().Sign() < 0 || r.Num().Cmp(big.NewInt(180)) > 0 {
		return 0, false
	}
	v := int(r.Num().Int64())
	return v, v%5 == 0
}

// validHistoryURL is validFeedURL plus the stricter rule of history entries
// (S3): no Unicode space (U+00A0, U+2003...) and no control character. Other
// format characters, such as U+200C, stay valid. Existing kinds keep
// validFeedURL unchanged.
func validHistoryURL(s string) bool {
	for _, r := range s {
		if unicode.IsSpace(r) || unicode.IsControl(r) {
			return false
		}
	}
	return validFeedURL(s)
}

func validFeedURL(s string) bool {
	if s == "" || len(s) > maxFeedURLBytes || !utf8.ValidString(s) {
		return false
	}
	for _, r := range s {
		if r <= ' ' || r == 0x7f || unicode.IsControl(r) {
			return false
		}
	}
	u, err := url.Parse(s)
	// Usernames and passwords never sync (D14): a URL with userinfo is refused.
	// Private feed tokens in the path or query are fine.
	if err != nil || u.Hostname() == "" || u.User != nil {
		return false
	}
	scheme := strings.ToLower(u.Scheme)
	return scheme == "http" || scheme == "https"
}

func validGUID(s string) bool {
	return s != "" && len(s) <= maxGUIDBytes && utf8.ValidString(s) && !strings.ContainsRune(s, 0)
}

// guidHasUserInfoRE is an http(s) URL with `user@` or `user:password@` in its
// authority. The app uses the audio URL as the episode identifier for a feed
// without GUIDs, so a private feed's login can be inside it. Same rule as the
// app's `guidHasUserInfo` (`app/lib/domain/guid_credentials.dart`).
var guidHasUserInfoRE = regexp.MustCompile(`(?i)^https?://[^/?#]*@`)

// guidHasUserInfo says whether a GUID embeds credentials. Such an item is
// valid on the wire but is never stored or echoed: the sync write skips it
// silently (200), so a build that still sends it never gets stuck retrying,
// and a queue is stored without its entry. Never refuse: the rest of the
// request goes on.
func guidHasUserInfo(s string) bool { return guidHasUserInfoRE.MatchString(s) }

func validTitle(s string) bool {
	return utf8.RuneCountInString(s) <= maxTitleRunes && utf8.ValidString(s) && !strings.ContainsRune(s, 0)
}

// validTrimLevel is one of the silence-trimming levels a podcast may force; a
// podcast that follows the global setting has no level (null), never "".
func validTrimLevel(s string) bool {
	switch s {
	case "off", "light", "medium", "strong":
		return true
	}
	return false
}

// validAutoTranscribe is the per-podcast automatic transcription choice; a
// podcast that follows the general setting has none (null), never "".
func validAutoTranscribe(s string) bool { return s == "always" || s == "never" }

// validEpisodeSort is the per-podcast episode order and the default one; a
// podcast that follows the default has none (null), never "".
func validEpisodeSort(s string) bool {
	return s == "newest" || s == "oldest" || s == "longest" || s == "shortest"
}

// lastStationSetting is the setting that holds the station that played last
// (live radio, D52, S4.8.1): null, or a snapshot of the station and when it
// started. Its limits are those of a favourite station.
const lastStationSetting = "last_station"

type lastStationIn struct {
	ID          *string
	Name        *string
	StreamURL   *string
	Favicon     *string
	CountryCode *string
	Languages   []string
	HLS         *bool
	PlayedAt    *int64
}

func (l *lastStationIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"id", &l.ID, false}, jsonField{"name", &l.Name, false}, jsonField{"stream_url", &l.StreamURL, false},
		jsonField{"favicon", &l.Favicon, true}, jsonField{"country_code", &l.CountryCode, true},
		jsonField{"languages", &l.Languages, false}, jsonField{"hls", &l.HLS, false}, jsonField{"played_at", &l.PlayedAt, false})
}

// canonicalLastStation checks the value of the last_station setting (null or a
// station) and returns it as canonical JSON: the known keys in a fixed order,
// favicon and country_code always present.
func canonicalLastStation(raw json.RawMessage) (json.RawMessage, bool) {
	if string(bytes.TrimSpace(raw)) == "null" {
		return json.RawMessage("null"), true
	}
	var l lastStationIn
	if json.Unmarshal(raw, &l) != nil || l.ID == nil || l.Name == nil || l.StreamURL == nil || l.Languages == nil || l.HLS == nil || l.PlayedAt == nil {
		return nil, false
	}
	if !validRadioText(*l.ID, maxFavouriteStationIDRunes) || !validRadioText(*l.Name, maxFavouriteNameRunes) || !validFeedURL(*l.StreamURL) ||
		(l.Favicon != nil && !validFeedURL(*l.Favicon)) || (l.CountryCode != nil && !validCountryCode(*l.CountryCode)) ||
		len(l.Languages) > maxFavouriteLanguages || *l.PlayedAt < 0 || *l.PlayedAt > maxStatCounter {
		return nil, false
	}
	for _, lang := range l.Languages {
		if !validRadioText(lang, maxFavouriteLanguageRunes) {
			return nil, false
		}
	}
	b, err := json.Marshal(struct {
		ID          string   `json:"id"`
		Name        string   `json:"name"`
		StreamURL   string   `json:"stream_url"`
		Favicon     *string  `json:"favicon"`
		CountryCode *string  `json:"country_code"`
		Languages   []string `json:"languages"`
		HLS         bool     `json:"hls"`
		PlayedAt    int64    `json:"played_at"`
	}{*l.ID, *l.Name, *l.StreamURL, l.Favicon, l.CountryCode, l.Languages, *l.HLS, *l.PlayedAt})
	return b, err == nil
}

// validRadioText is 1 to max characters of valid UTF-8 without control
// characters (a station id, name or language).
func validRadioText(s string, max int) bool { return s != "" && validShortText(s, max) }

// validCountryCode is an ISO 3166-1 alpha-2 code in upper case.
func validCountryCode(s string) bool {
	return len(s) == 2 && s[0] >= 'A' && s[0] <= 'Z' && s[1] >= 'A' && s[1] <= 'Z'
}

// validPlatform is a platform a device can report; an unknown one is null.
func validPlatform(s string) bool {
	switch s {
	case "macos", "ios", "android", "windows", "linux":
		return true
	}
	return false
}

func validDeviceID(s string) bool {
	n := utf8.RuneCountInString(s)
	return n >= 1 && n <= maxSyncDeviceRunes && utf8.ValidString(s) && strings.IndexFunc(s, unicode.IsControl) < 0
}

// maxNumberText bounds the text of a setting number before it is parsed.
const maxNumberText = 32

// settingNumber returns the exact value of a JSON number (not rounded to a
// float first, so 15.0000000000000001 is not 15 and 0.49999999999999999 is
// below 0.5).
func settingNumber(raw json.RawMessage) (*big.Rat, bool) {
	text := strings.TrimSpace(string(raw))
	if len(text) == 0 || len(text) > maxNumberText {
		return nil, false
	}
	var f float64
	if err := json.Unmarshal([]byte(text), &f); err != nil { // not a JSON number
		return nil, false
	}
	r, ok := new(big.Rat).SetString(text)
	return r, ok
}

// settingResult is how canonicalSetting classifies a setting item.
type settingResult int

const (
	settingValid   settingResult = iota // a known key with a valid value
	settingInvalid                      // a known key with a value that is not valid for it
	settingUnknown                      // a key this server does not know
)

// canonicalSetting checks the typed value of a playback setting and returns it
// as canonical JSON (so 15.0 is stored and returned as 15). An unknown key is
// reported apart from an invalid value: the first is skipped by the caller (a
// newer app), the second refuses the request.
func canonicalSetting(name string, raw json.RawMessage) (json.RawMessage, settingResult) {
	oneOf := func(r *big.Rat, allowed ...int64) (int64, bool) {
		if !r.IsInt() {
			return 0, false
		}
		for _, a := range allowed {
			if r.Num().Cmp(big.NewInt(a)) == 0 {
				return a, true
			}
		}
		return 0, false
	}
	var out any
	switch name {
	case "playback_speed":
		r, ok := settingNumber(raw)
		if !ok || r.Cmp(big.NewRat(1, 2)) < 0 || r.Cmp(big.NewRat(3, 1)) > 0 {
			return nil, settingInvalid
		}
		out, _ = r.Float64()
	case "skip_back_seconds", "skip_forward_seconds":
		r, ok := settingNumber(raw)
		if !ok {
			return nil, settingInvalid
		}
		allowed := []int64{5, 10, 15, 30, 45, 60}
		if name == "skip_forward_seconds" {
			allowed = []int64{10, 15, 30, 45, 60, 90}
		}
		n, ok := oneOf(r, allowed...)
		if !ok {
			return nil, settingInvalid
		}
		out = n
	case "autoplay_queue", "continue_with_podcast":
		var b bool
		if json.Unmarshal(raw, &b) != nil || strings.TrimSpace(string(raw)) == "null" {
			return nil, settingInvalid
		}
		out = b
	case "default_episode_sort":
		var str string
		if json.Unmarshal(raw, &str) != nil || !validEpisodeSort(str) {
			return nil, settingInvalid
		}
		out = str
	case lastStationSetting:
		v, ok := canonicalLastStation(raw)
		if !ok {
			return nil, settingInvalid
		}
		return v, settingValid
	case "headset_buttons":
		var str string
		if json.Unmarshal(raw, &str) != nil || (str != "skip" && str != "episode") {
			return nil, settingInvalid
		}
		out = str
	default:
		return nil, settingUnknown
	}
	b, err := json.Marshal(out)
	if err != nil {
		return nil, settingInvalid
	}
	return b, settingValid
}
