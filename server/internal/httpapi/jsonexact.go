package httpapi

import (
	"bytes"
	"encoding/json"
	"errors"
)

// encoding/json matches object keys to struct fields case-insensitively, so a
// key such as "TITLE" would silently overwrite "title". The request types
// below implement json.Unmarshaler with decodeObject instead, which picks
// exactly the keys it knows (case-sensitive) and ignores every other key.

var (
	errNotObject = errors.New("not a JSON object")
	errNullField = errors.New("null where a value is required")
)

// jsonField is one known key of an object and where its value goes. A field
// that is not nullable refuses an explicit JSON null (an omitted key is fine);
// a nullable one treats null like an omitted key.
type jsonField struct {
	name     string
	into     any
	nullable bool
}

// nullKeeper marks a destination that wants to see an explicit JSON null
// (and tells it apart from an omitted key) instead of having it skipped.
type nullKeeper interface{ keepsNull() }

// decodeObject decodes data, which must be a JSON object (null is not one),
// into the known fields.
func decodeObject(data []byte, fields ...jsonField) error {
	var m map[string]json.RawMessage
	if err := json.Unmarshal(data, &m); err != nil {
		return err
	}
	if m == nil {
		return errNotObject
	}
	for _, f := range fields {
		raw, ok := m[f.name]
		if !ok {
			continue
		}
		if _, keep := f.into.(nullKeeper); !keep && bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
			if !f.nullable {
				return errNullField
			}
			continue
		}
		if err := json.Unmarshal(raw, f.into); err != nil {
			return err
		}
	}
	return nil
}

// ---- account requests ----

func (r *codeRequest) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"email", &r.Email, true}, jsonField{"locale", &r.Locale, true})
}

func (r *tokenRequest) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"email", &r.Email, true}, jsonField{"code", &r.Code, true}, jsonField{"device_name", &r.DeviceName, true})
}

func (r *refreshRequest) UnmarshalJSON(b []byte) error {
	return decodeObject(b, jsonField{"refresh_token", &r.RefreshToken, true})
}

// ---- sync requests ----

func (r *syncRequest) UnmarshalJSON(b []byte) error {
	return decodeObject(b, jsonField{"cursor", &r.Cursor, true}, jsonField{"changes", &r.Changes, false})
}

func (c *syncChanges) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"subscriptions", &c.Subscriptions, false},
		jsonField{"episode_states", &c.EpisodeStates, false},
		jsonField{"queue", &c.Queue, true},
		jsonField{"settings", &c.Settings, false},
		jsonField{"podcast_settings", &c.PodcastSettings, false},
		jsonField{"history", &c.History, false},
		jsonField{"listening_stats", &c.ListeningStats, false},
		jsonField{"episode_archive", &c.EpisodeArchive, false},
		jsonField{"smart_list", &c.SmartList, false}, jsonField{"bookmark", &c.Bookmark, false},
		jsonField{"folder", &c.Folder, false}, jsonField{"podcast_folder", &c.PodcastFolder, false}, jsonField{"episode_sort", &c.EpisodeSort, false},
		jsonField{"radio_favourite", &c.RadioFavourite, false},
		jsonField{"generated_transcript", &c.GeneratedTranscript, false})
}

func (s *syncSubscriptionIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"feed_url", &s.FeedURL, true}, jsonField{"title", &s.Title, true}, jsonField{"added_at", &s.AddedAt, true},
		jsonField{"removed", &s.Removed, true}, jsonField{"updated_at", &s.UpdatedAt, true}, jsonField{"device_id", &s.DeviceID, true})
}

func (e *syncEpisodeStateIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"feed_url", &e.FeedURL, true}, jsonField{"guid", &e.GUID, true}, jsonField{"position_ms", &e.PositionMS, true},
		jsonField{"played", &e.Played, true}, jsonField{"played_at", &e.PlayedAt, true},
		jsonField{"updated_at", &e.UpdatedAt, true}, jsonField{"device_id", &e.DeviceID, true})
}

func (e *syncQueueEntryIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b, jsonField{"feed_url", &e.FeedURL, true}, jsonField{"guid", &e.GUID, true})
}

func (q *syncQueueIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"items", &q.Items, true}, jsonField{"updated_at", &q.UpdatedAt, true}, jsonField{"device_id", &q.DeviceID, true})
}

func (s *syncSettingIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"key", &s.Name, true}, jsonField{"value", &s.Value, true},
		jsonField{"updated_at", &s.UpdatedAt, true}, jsonField{"device_id", &s.DeviceID, true})
}

func (p *syncPodcastSettingsIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"feed_url", &p.FeedURL, true}, jsonField{"speed", &p.Speed, true},
		jsonField{"skip_intro_seconds", &p.SkipIntroSeconds, true}, jsonField{"skip_outro_seconds", &p.SkipOutroSeconds, true},
		jsonField{"trim_level", &p.TrimLevel, true}, jsonField{"voice_boost", &p.VoiceBoost, true}, jsonField{"skip_sponsor_chapters", &p.SkipSponsorChapters, true}, jsonField{"auto_transcribe", &p.AutoTranscribe, true},
		jsonField{"updated_at", &p.UpdatedAt, true}, jsonField{"device_id", &p.DeviceID, true})
}

func (h *syncHistoryIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"feed_url", &h.FeedURL, true}, jsonField{"guid", &h.GUID, true}, jsonField{"listened_at", &h.ListenedAt, true},
		jsonField{"episode_title", &h.EpisodeTitle, true}, jsonField{"podcast_title", &h.PodcastTitle, true},
		jsonField{"image_url", &h.ImageURL, true}, jsonField{"enclosure_url", &h.EnclosureURL, true},
		jsonField{"duration_ms", &h.DurationMS, true}, jsonField{"published_at", &h.PublishedAt, true},
		jsonField{"removed", &h.Removed, true}, jsonField{"updated_at", &h.UpdatedAt, true}, jsonField{"device_id", &h.DeviceID, true})
}

func (l *syncListeningStatIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"day", &l.Day, true}, jsonField{"feed_url", &l.FeedURL, true}, jsonField{"device_id", &l.DeviceID, true},
		jsonField{"listened_ms", &l.ListenedMS, true}, jsonField{"speed_saved_ms", &l.SpeedSavedMS, true},
		jsonField{"skip_saved_ms", &l.SkipSavedMS, true},
		jsonField{"trim_saved_ms", &l.TrimSavedMS, true}, jsonField{"updated_at", &l.UpdatedAt, true})
}

func (a *syncEpisodeArchiveIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"feed_url", &a.FeedURL, true}, jsonField{"guid", &a.GUID, true}, jsonField{"archived", &a.Archived, true},
		jsonField{"updated_at", &a.UpdatedAt, true}, jsonField{"device_id", &a.DeviceID, true})
}

func (l *syncSmartListIn) UnmarshalJSON(b []byte) error {
	return decodeObject(b,
		jsonField{"id", &l.ID, true}, jsonField{"name", &l.Name, true}, jsonField{"colour", &l.Colour, true},
		jsonField{"definition", &l.Definition, true}, jsonField{"removed", &l.Removed, true},
		jsonField{"updated_at", &l.UpdatedAt, true}, jsonField{"device_id", &l.DeviceID, true})
}

func (b *syncBookmarkIn) UnmarshalJSON(d []byte) error {
	return decodeObject(d,
		jsonField{"id", &b.ID, true}, jsonField{"feed_url", &b.FeedURL, true}, jsonField{"guid", &b.GUID, true},
		jsonField{"position_ms", &b.PositionMS, true}, jsonField{"note", &b.Note, true}, jsonField{"created_at", &b.CreatedAt, true},
		jsonField{"removed", &b.Removed, true}, jsonField{"updated_at", &b.UpdatedAt, true}, jsonField{"device_id", &b.DeviceID, true})
}

func (f *syncFolderIn) UnmarshalJSON(d []byte) error {
	return decodeObject(d,
		jsonField{"id", &f.ID, true}, jsonField{"name", &f.Name, true}, jsonField{"colour", &f.Colour, true}, jsonField{"icon", &f.Icon, true},
		jsonField{"position", &f.Position, true}, jsonField{"removed", &f.Removed, true},
		jsonField{"updated_at", &f.UpdatedAt, true}, jsonField{"device_id", &f.DeviceID, true})
}

func (f *syncPodcastFolderIn) UnmarshalJSON(d []byte) error {
	return decodeObject(d,
		jsonField{"feed_url", &f.FeedURL, true}, jsonField{"folder_id", &f.FolderID, true},
		jsonField{"updated_at", &f.UpdatedAt, true}, jsonField{"device_id", &f.DeviceID, true})
}

func (e *syncEpisodeSortIn) UnmarshalJSON(d []byte) error {
	return decodeObject(d,
		jsonField{"feed_url", &e.FeedURL, true}, jsonField{"sort", &e.Sort, true},
		jsonField{"updated_at", &e.UpdatedAt, true}, jsonField{"device_id", &e.DeviceID, true})
}

func (f *syncRadioFavouriteIn) UnmarshalJSON(d []byte) error {
	return decodeObject(d,
		jsonField{"station_id", &f.StationID, true}, jsonField{"name", &f.Name, true}, jsonField{"stream_url", &f.StreamURL, true},
		jsonField{"favicon", &f.Favicon, true}, jsonField{"country_code", &f.CountryCode, true}, jsonField{"languages", &f.Languages, false},
		jsonField{"hls", &f.HLS, true}, jsonField{"position", &f.Position, true}, jsonField{"removed", &f.Removed, true},
		jsonField{"updated_at", &f.UpdatedAt, true}, jsonField{"device_id", &f.DeviceID, true})
}

func (g *syncGeneratedTranscriptIn) UnmarshalJSON(d []byte) error {
	return decodeObject(d,
		jsonField{"id", &g.ID, true}, jsonField{"feed_url", &g.FeedURL, true}, jsonField{"guid", &g.GUID, true},
		jsonField{"language", &g.Language, true}, jsonField{"model", &g.Model, true}, jsonField{"size", &g.Size, true},
		jsonField{"sha256", &g.SHA256, true}, jsonField{"created_at", &g.CreatedAt, true}, jsonField{"removed", &g.Removed, true},
		jsonField{"updated_at", &g.UpdatedAt, true}, jsonField{"device_id", &g.DeviceID, true}, jsonField{"platform", &g.Platform, true})
}
