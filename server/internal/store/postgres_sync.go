package store

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"sort"
	"strings"

	"github.com/jackc/pgx/v5"
)

// Sync runs in one READ COMMITTED transaction. Lock order: the user row
// (FOR KEY SHARE, so syncs do not block each other on it, but account deletion
// waits for them) -> the user's sync_cursors row (FOR UPDATE: syncs of one
// user serialize here) -> item rows (taken by the upserts). DeleteUser takes
// the user row FOR UPDATE and then the cascade deletes the cursor and item
// rows: the same order, so the two cannot deadlock. A sync never takes the
// per-address advisory lock, session or refresh token locks. The generated
// transcript upserts run in id order (stable, so repeats of one id keep their
// request order) and DeleteIfStale locks the same metadata rows in id order
// without the cursor row: every transaction takes those rows in ascending id,
// so a sync and a cleanup cannot wait on each other's rows in a cycle.
func (p *Postgres) Sync(ctx context.Context, in SyncParams) (SyncResult, error) {
	if in.Limit <= 0 {
		in.Limit = SyncPageSize
	}
	var res SyncResult
	err := p.inTx(ctx, "sync", func(tx pgx.Tx) (bool, error) {
		var one int
		err := tx.QueryRow(ctx, "SELECT 1 FROM users WHERE id = $1 FOR KEY SHARE", in.UserID).Scan(&one)
		if errors.Is(err, pgx.ErrNoRows) {
			return false, ErrNotFound // no such user, or deleted while we waited
		}
		if err != nil {
			return false, fail("sync", err)
		}
		if _, err := tx.Exec(ctx, "INSERT INTO sync_cursors (user_id) VALUES ($1) ON CONFLICT DO NOTHING", in.UserID); err != nil {
			return false, fail("sync", err)
		}
		var last int64
		if err := tx.QueryRow(ctx, "SELECT last_seq FROM sync_cursors WHERE user_id = $1 FOR UPDATE", in.UserID).Scan(&last); err != nil {
			return false, fail("sync", err)
		}
		if in.Cursor < 0 || in.Cursor > last {
			return false, ErrInvalidCursor
		}

		// next stores one item (the statement is an upsert that only writes
		// when the stamp is greater) and takes the next number if it did.
		next := func(sql string, args func(seq int64) []any) error {
			tag, err := tx.Exec(ctx, sql, args(last+1)...)
			if err != nil {
				return fail("sync", err)
			}
			if tag.RowsAffected() == 1 {
				last++
			}
			return nil
		}
		for _, s := range in.Changes.Subscriptions {
			s.UpdatedAt = ClampUpdatedAt(s.UpdatedAt, in.Now)
			if err := next(upsertSubscription, func(seq int64) []any {
				return []any{in.UserID, s.FeedURL, s.Title, s.AddedAt, s.Removed, s.UpdatedAt, s.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, e := range in.Changes.EpisodeStates {
			e.UpdatedAt = ClampUpdatedAt(e.UpdatedAt, in.Now)
			if err := next(upsertEpisodeState, func(seq int64) []any {
				return []any{in.UserID, e.FeedURL, e.GUID, e.PositionMS, e.Played, e.PlayedAt, e.UpdatedAt, e.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		if q := in.Changes.Queue; q != nil {
			items, err := json.Marshal(queueJSON(q.Items))
			if err != nil {
				return false, fail("sync", err)
			}
			if err := next(upsertQueue, func(seq int64) []any {
				return []any{in.UserID, string(items), ClampUpdatedAt(q.UpdatedAt, in.Now), q.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, s := range in.Changes.Settings {
			s.UpdatedAt = ClampUpdatedAt(s.UpdatedAt, in.Now)
			if err := next(upsertSetting, func(seq int64) []any {
				return []any{in.UserID, s.Key, string(s.Value), s.UpdatedAt, s.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, c := range in.Changes.PodcastSettings {
			c.UpdatedAt = ClampUpdatedAt(c.UpdatedAt, in.Now)
			if err := next(upsertPodcastSettings, func(seq int64) []any {
				return []any{in.UserID, c.FeedURL, c.SpeedTenths, c.SkipIntroSeconds, c.SkipOutroSeconds, c.TrimLevel, c.VoiceBoost, c.SkipSponsorChapters, c.AutoTranscribe, c.UpdatedAt, c.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, h := range in.Changes.History {
			h.UpdatedAt = ClampUpdatedAt(h.UpdatedAt, in.Now)
			h.ListenedAt = ClampListenedAt(h.ListenedAt, in.Now)
			if err := next(upsertHistory, func(seq int64) []any {
				return []any{in.UserID, h.FeedURL, h.GUID, h.ListenedAt, h.EpisodeTitle, h.PodcastTitle, h.ImageURL, h.EnclosureURL,
					h.DurationMS, h.PublishedAt, h.Removed, h.UpdatedAt, h.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, l := range in.Changes.ListeningStats {
			l.UpdatedAt = ClampUpdatedAt(l.UpdatedAt, in.Now)
			if err := next(upsertListeningStat, func(seq int64) []any {
				return []any{in.UserID, l.Day, l.FeedURL, l.DeviceID, l.ListenedMS, l.SpeedSavedMS, l.SkipSavedMS, l.TrimSavedMS, l.UpdatedAt, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, a := range in.Changes.EpisodeArchive {
			a.UpdatedAt = ClampUpdatedAt(a.UpdatedAt, in.Now)
			if err := next(upsertEpisodeArchive, func(seq int64) []any {
				return []any{in.UserID, a.FeedURL, a.GUID, a.Archived, a.UpdatedAt, a.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, l := range in.Changes.SmartList {
			l.UpdatedAt = ClampUpdatedAt(l.UpdatedAt, in.Now)
			if err := next(upsertSmartList, func(seq int64) []any {
				return []any{in.UserID, l.ID, l.Name, l.Colour, string(l.Definition), l.Removed, l.UpdatedAt, l.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, b := range in.Changes.Bookmark {
			b.UpdatedAt = ClampUpdatedAt(b.UpdatedAt, in.Now)
			b.CreatedAt = ClampListenedAt(b.CreatedAt, in.Now)
			if err := next(upsertBookmark, func(seq int64) []any {
				return []any{in.UserID, b.ID, b.FeedURL, b.GUID, b.PositionMS, b.Note, b.CreatedAt, b.Removed, b.UpdatedAt, b.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, f := range in.Changes.Folder {
			f.UpdatedAt = ClampUpdatedAt(f.UpdatedAt, in.Now)
			if err := next(upsertFolder, func(seq int64) []any {
				return []any{in.UserID, f.ID, f.Name, f.Colour, f.Icon, f.Position, f.Removed, f.UpdatedAt, f.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, f := range in.Changes.PodcastFolder {
			f.UpdatedAt = ClampUpdatedAt(f.UpdatedAt, in.Now)
			if err := next(upsertPodcastFolder, func(seq int64) []any {
				return []any{in.UserID, f.FeedURL, f.FolderID, f.UpdatedAt, f.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, e := range in.Changes.EpisodeSort {
			e.UpdatedAt = ClampUpdatedAt(e.UpdatedAt, in.Now)
			if err := next(upsertEpisodeSort, func(seq int64) []any {
				return []any{in.UserID, e.FeedURL, e.Sort, e.UpdatedAt, e.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		for _, f := range in.Changes.RadioFavourite {
			f.UpdatedAt = ClampUpdatedAt(f.UpdatedAt, in.Now)
			languages := f.Languages
			if languages == nil {
				languages = []string{} // NOT NULL: no languages is an empty array
			}
			if err := next(upsertRadioFavourite, func(seq int64) []any {
				return []any{in.UserID, f.StationID, f.Name, f.StreamURL, f.Favicon, f.CountryCode, languages, f.HLS, f.Position, f.Removed, f.UpdatedAt, f.DeviceID, seq}
			}); err != nil {
				return false, err
			}
		}
		var stale []string
		gts := slices.Clone(in.Changes.GeneratedTranscript)
		slices.SortStableFunc(gts, func(a, b SyncGeneratedTranscript) int { return strings.Compare(a.ID, b.ID) })
		for _, g := range gts {
			g.UpdatedAt = ClampUpdatedAt(g.UpdatedAt, in.Now)
			g.CreatedAt = ClampListenedAt(g.CreatedAt, in.Now)
			var removed bool
			var sha string
			// A row comes back only when the item won the merge.
			err := tx.QueryRow(ctx, upsertGeneratedTranscript, in.UserID, g.ID, g.FeedURL, g.GUID, g.Language, g.Model, g.Size, g.SHA256,
				g.CreatedAt, g.Removed, g.UpdatedAt, g.DeviceID, last+1, g.Platform).Scan(&removed, &sha)
			if errors.Is(err, pgx.ErrNoRows) {
				continue
			}
			if err != nil {
				return false, fail("sync", err)
			}
			last++
			if !slices.Contains(stale, g.ID) {
				stale = append(stale, g.ID)
			}
		}
		if _, err := tx.Exec(ctx, "UPDATE sync_cursors SET last_seq = $2 WHERE user_id = $1 AND last_seq <> $2", in.UserID, last); err != nil {
			return false, fail("sync", err)
		}

		changes, err := readSyncChanges(ctx, tx, in.UserID, in.Cursor, in.Limit+1)
		if err != nil {
			return false, err
		}
		res = SyncResult{Cursor: in.Cursor, Changes: changes, StaleBlobs: stale}
		if len(changes) > in.Limit {
			res.Changes, res.More = changes[:in.Limit], true
		}
		if n := len(res.Changes); n > 0 {
			res.Cursor = res.Changes[n-1].Seq
		}
		return true, nil
	})
	if err != nil {
		return SyncResult{}, err
	}
	return res, nil
}

// The upserts write only when (updated_at, device_id) is greater than the
// stored pair (row comparison; device_id is COLLATE "C", so bytewise like
// SyncStamp.After), which is what makes the affected-row count tell whether
// the change was stored.
const (
	upsertSubscription = `
INSERT INTO sync_subscriptions AS t (user_id, feed_url, title, added_at, removed, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
ON CONFLICT (user_id, feed_url) DO UPDATE SET title = EXCLUDED.title, added_at = EXCLUDED.added_at,
  removed = EXCLUDED.removed, updated_at = EXCLUDED.updated_at, device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertEpisodeState = `
INSERT INTO sync_episode_states AS t (user_id, feed_url, guid, position_ms, played, played_at, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
ON CONFLICT (user_id, feed_url, guid) DO UPDATE SET position_ms = EXCLUDED.position_ms, played = EXCLUDED.played,
  played_at = EXCLUDED.played_at, updated_at = EXCLUDED.updated_at, device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertQueue = `
INSERT INTO sync_queues AS t (user_id, items, updated_at, device_id, seq)
VALUES ($1, $2::jsonb, $3, $4, $5)
ON CONFLICT (user_id) DO UPDATE SET items = EXCLUDED.items, updated_at = EXCLUDED.updated_at,
  device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	// speed travels as tenths (smallint) so the number is exact end to end.
	upsertPodcastSettings = `
INSERT INTO sync_podcast_settings AS t (user_id, feed_url, speed, skip_intro_seconds, skip_outro_seconds, trim_level, voice_boost, skip_sponsor_chapters, auto_transcribe, updated_at, device_id, seq)
VALUES ($1, $2, $3::smallint / 10.0, $4, $5, $6, $7, $8, $9, $10, $11, $12)
ON CONFLICT (user_id, feed_url) DO UPDATE SET speed = EXCLUDED.speed, skip_intro_seconds = EXCLUDED.skip_intro_seconds,
  skip_outro_seconds = EXCLUDED.skip_outro_seconds, trim_level = EXCLUDED.trim_level, voice_boost = EXCLUDED.voice_boost, skip_sponsor_chapters = EXCLUDED.skip_sponsor_chapters, auto_transcribe = EXCLUDED.auto_transcribe, updated_at = EXCLUDED.updated_at, device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertHistory = `
INSERT INTO sync_history AS t (user_id, feed_url, guid, listened_at, episode_title, podcast_title, image_url, enclosure_url,
  duration_ms, published_at, removed, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
ON CONFLICT (user_id, feed_url, guid) DO UPDATE SET listened_at = EXCLUDED.listened_at, episode_title = EXCLUDED.episode_title,
  podcast_title = EXCLUDED.podcast_title, image_url = EXCLUDED.image_url, enclosure_url = EXCLUDED.enclosure_url,
  duration_ms = EXCLUDED.duration_ms, published_at = EXCLUDED.published_at, removed = EXCLUDED.removed,
  updated_at = EXCLUDED.updated_at, device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	// The device id is part of the key, so a conflict is always the same
	// device's row and the stamp comparison decides between two uploads of it.
	upsertListeningStat = `
INSERT INTO sync_listening_stats AS t (user_id, day, feed_url, device_id, listened_ms, speed_saved_ms, skip_saved_ms, trim_saved_ms, updated_at, seq)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
ON CONFLICT (user_id, day, feed_url, device_id) DO UPDATE SET listened_ms = EXCLUDED.listened_ms,
  speed_saved_ms = EXCLUDED.speed_saved_ms, skip_saved_ms = EXCLUDED.skip_saved_ms, trim_saved_ms = EXCLUDED.trim_saved_ms, updated_at = EXCLUDED.updated_at, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertEpisodeArchive = `
INSERT INTO sync_episode_archive AS t (user_id, feed_url, guid, archived, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6, $7)
ON CONFLICT (user_id, feed_url, guid) DO UPDATE SET archived = EXCLUDED.archived, updated_at = EXCLUDED.updated_at,
  device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertSmartList = `
INSERT INTO sync_smart_lists AS t (user_id, id, name, colour, definition, removed, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5::jsonb, $6, $7, $8, $9)
ON CONFLICT (user_id, id) DO UPDATE SET name = EXCLUDED.name, colour = EXCLUDED.colour, definition = EXCLUDED.definition,
  removed = EXCLUDED.removed, updated_at = EXCLUDED.updated_at, device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertBookmark = `
INSERT INTO sync_bookmarks AS t (user_id, id, feed_url, guid, position_ms, note, created_at, removed, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
ON CONFLICT (user_id, id) DO UPDATE SET feed_url = EXCLUDED.feed_url, guid = EXCLUDED.guid, position_ms = EXCLUDED.position_ms,
  note = EXCLUDED.note, created_at = EXCLUDED.created_at, removed = EXCLUDED.removed, updated_at = EXCLUDED.updated_at,
  device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertFolder = `
INSERT INTO sync_folders AS t (user_id, id, name, colour, icon, position, removed, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
ON CONFLICT (user_id, id) DO UPDATE SET name = EXCLUDED.name, colour = EXCLUDED.colour, icon = EXCLUDED.icon, position = EXCLUDED.position,
  removed = EXCLUDED.removed, updated_at = EXCLUDED.updated_at, device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertPodcastFolder = `
INSERT INTO sync_podcast_folders AS t (user_id, feed_url, folder_id, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6)
ON CONFLICT (user_id, feed_url) DO UPDATE SET folder_id = EXCLUDED.folder_id, updated_at = EXCLUDED.updated_at,
  device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertEpisodeSort = `
INSERT INTO sync_episode_sorts AS t (user_id, feed_url, sort, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6)
ON CONFLICT (user_id, feed_url) DO UPDATE SET sort = EXCLUDED.sort, updated_at = EXCLUDED.updated_at,
  device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertRadioFavourite = `
INSERT INTO sync_radio_favourites AS t (user_id, station_id, name, stream_url, favicon, country_code, languages, hls, position, removed, updated_at, device_id, seq)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
ON CONFLICT (user_id, station_id) DO UPDATE SET name = EXCLUDED.name, stream_url = EXCLUDED.stream_url, favicon = EXCLUDED.favicon,
  country_code = EXCLUDED.country_code, languages = EXCLUDED.languages, hls = EXCLUDED.hls, position = EXCLUDED.position,
  removed = EXCLUDED.removed, updated_at = EXCLUDED.updated_at, device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
	upsertGeneratedTranscript = `
INSERT INTO sync_generated_transcripts AS t (user_id, id, feed_url, guid, language, model, size, sha256, created_at, removed, updated_at, device_id, seq, platform)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
ON CONFLICT (user_id, id) DO UPDATE SET feed_url = EXCLUDED.feed_url, guid = EXCLUDED.guid, language = EXCLUDED.language,
  model = EXCLUDED.model, size = EXCLUDED.size, sha256 = EXCLUDED.sha256, created_at = EXCLUDED.created_at, removed = EXCLUDED.removed,
  updated_at = EXCLUDED.updated_at, device_id = EXCLUDED.device_id, seq = EXCLUDED.seq, platform = EXCLUDED.platform
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)
RETURNING t.removed, t.sha256`
	upsertSetting = `
INSERT INTO sync_settings AS t (user_id, key, value, updated_at, device_id, seq)
VALUES ($1, $2, $3::jsonb, $4, $5, $6)
ON CONFLICT (user_id, key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at,
  device_id = EXCLUDED.device_id, seq = EXCLUDED.seq
WHERE (t.updated_at, t.device_id) < (EXCLUDED.updated_at, EXCLUDED.device_id)`
)

type queueEntryJSON struct {
	FeedURL string `json:"feed_url"`
	GUID    string `json:"guid"`
}

func queueJSON(items []SyncQueueEntry) []queueEntryJSON {
	out := make([]queueEntryJSON, len(items)) // never nil: an empty queue is []
	for i, it := range items {
		out[i] = queueEntryJSON{FeedURL: it.FeedURL, GUID: it.GUID}
	}
	return out
}

// readSyncChanges returns up to limit items with seq > cursor, ordered by seq
// across the thirteen kinds: each kind's first limit items by seq, merged.
func readSyncChanges(ctx context.Context, tx pgx.Tx, user string, cursor int64, limit int) ([]SyncChange, error) {
	var out []SyncChange

	rows, err := tx.Query(ctx, `SELECT seq, feed_url, title, added_at, removed, updated_at, device_id
		FROM sync_subscriptions WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var s SyncSubscription
		if err := rows.Scan(&c.Seq, &s.FeedURL, &s.Title, &s.AddedAt, &s.Removed, &s.UpdatedAt, &s.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.Subscription = &s
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, feed_url, guid, position_ms, played, played_at, updated_at, device_id
		FROM sync_episode_states WHERE user_id = $1 AND seq > $2`+withoutCredentials+` ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var e SyncEpisodeState
		if err := rows.Scan(&c.Seq, &e.FeedURL, &e.GUID, &e.PositionMS, &e.Played, &e.PlayedAt, &e.UpdatedAt, &e.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.EpisodeState = &e
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	var c SyncChange
	var q SyncQueue
	var raw []byte
	err = tx.QueryRow(ctx, `SELECT seq, items, updated_at, device_id FROM sync_queues WHERE user_id = $1 AND seq > $2`,
		user, cursor).Scan(&c.Seq, &raw, &q.UpdatedAt, &q.DeviceID)
	switch {
	case errors.Is(err, pgx.ErrNoRows):
	case err != nil:
		return nil, fail("sync", err)
	default:
		var entries []queueEntryJSON
		if err := json.Unmarshal(raw, &entries); err != nil {
			return nil, &dbError{op: "sync", why: "stored queue is not valid"}
		}
		q.Items = make([]SyncQueueEntry, 0, len(entries))
		for _, e := range entries {
			if !GUIDHasUserInfo(e.GUID) { // a legacy row: never returned
				q.Items = append(q.Items, SyncQueueEntry(e))
			}
		}
		c.Queue = &q
		out = append(out, c)
	}

	rows, err = tx.Query(ctx, `SELECT seq, key, value, updated_at, device_id
		FROM sync_settings WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var s SyncSetting
		var v []byte
		if err := rows.Scan(&c.Seq, &s.Key, &v, &s.UpdatedAt, &s.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		s.Value = json.RawMessage(v)
		c.Setting = &s
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, feed_url, (speed * 10)::smallint, skip_intro_seconds, skip_outro_seconds, trim_level, voice_boost, skip_sponsor_chapters, auto_transcribe, updated_at, device_id
		FROM sync_podcast_settings WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var p SyncPodcastSettings
		var tenths *int16
		if err := rows.Scan(&c.Seq, &p.FeedURL, &tenths, &p.SkipIntroSeconds, &p.SkipOutroSeconds, &p.TrimLevel, &p.VoiceBoost, &p.SkipSponsorChapters, &p.AutoTranscribe, &p.UpdatedAt, &p.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		if tenths != nil {
			v := int(*tenths)
			p.SpeedTenths = &v
		}
		c.PodcastSettings = &p
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, feed_url, guid, listened_at, episode_title, podcast_title, image_url, enclosure_url,
		duration_ms, published_at, removed, updated_at, device_id
		FROM sync_history WHERE user_id = $1 AND seq > $2`+withoutCredentials+` ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var h SyncHistory
		if err := rows.Scan(&c.Seq, &h.FeedURL, &h.GUID, &h.ListenedAt, &h.EpisodeTitle, &h.PodcastTitle, &h.ImageURL, &h.EnclosureURL,
			&h.DurationMS, &h.PublishedAt, &h.Removed, &h.UpdatedAt, &h.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.History = &h
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, day, feed_url, device_id, listened_ms, speed_saved_ms, skip_saved_ms, trim_saved_ms, updated_at
		FROM sync_listening_stats WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var l SyncListeningStat
		if err := rows.Scan(&c.Seq, &l.Day, &l.FeedURL, &l.DeviceID, &l.ListenedMS, &l.SpeedSavedMS, &l.SkipSavedMS, &l.TrimSavedMS, &l.UpdatedAt); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.ListeningStat = &l
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, feed_url, guid, archived, updated_at, device_id
		FROM sync_episode_archive WHERE user_id = $1 AND seq > $2`+withoutCredentials+` ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var a SyncEpisodeArchive
		if err := rows.Scan(&c.Seq, &a.FeedURL, &a.GUID, &a.Archived, &a.UpdatedAt, &a.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.EpisodeArchive = &a
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, id::text, name, colour, definition, removed, updated_at, device_id
		FROM sync_smart_lists WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var l SyncSmartList
		var def []byte
		if err := rows.Scan(&c.Seq, &l.ID, &l.Name, &l.Colour, &def, &l.Removed, &l.UpdatedAt, &l.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		l.Definition = json.RawMessage(def)
		c.SmartList = &l
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, id::text, feed_url, guid, position_ms, note, created_at, removed, updated_at, device_id
		FROM sync_bookmarks WHERE user_id = $1 AND seq > $2`+withoutCredentials+` ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var b SyncBookmark
		if err := rows.Scan(&c.Seq, &b.ID, &b.FeedURL, &b.GUID, &b.PositionMS, &b.Note, &b.CreatedAt, &b.Removed, &b.UpdatedAt, &b.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.Bookmark = &b
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, id::text, name, colour, icon, position, removed, updated_at, device_id
		FROM sync_folders WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var f SyncFolder
		if err := rows.Scan(&c.Seq, &f.ID, &f.Name, &f.Colour, &f.Icon, &f.Position, &f.Removed, &f.UpdatedAt, &f.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.Folder = &f
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, feed_url, folder_id::text, updated_at, device_id
		FROM sync_podcast_folders WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var f SyncPodcastFolder
		if err := rows.Scan(&c.Seq, &f.FeedURL, &f.FolderID, &f.UpdatedAt, &f.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.PodcastFolder = &f
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, feed_url, sort, updated_at, device_id
		FROM sync_episode_sorts WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var e SyncEpisodeSort
		if err := rows.Scan(&c.Seq, &e.FeedURL, &e.Sort, &e.UpdatedAt, &e.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.EpisodeSort = &e
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, station_id, name, stream_url, favicon, country_code, languages, hls, position, removed, updated_at, device_id
		FROM sync_radio_favourites WHERE user_id = $1 AND seq > $2 ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var f SyncRadioFavourite
		if err := rows.Scan(&c.Seq, &f.StationID, &f.Name, &f.StreamURL, &f.Favicon, &f.CountryCode, &f.Languages, &f.HLS, &f.Position, &f.Removed, &f.UpdatedAt, &f.DeviceID); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.RadioFavourite = &f
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	rows, err = tx.Query(ctx, `SELECT seq, id, feed_url, guid, language, model, size, sha256, created_at, removed, updated_at, device_id, platform
		FROM sync_generated_transcripts WHERE user_id = $1 AND seq > $2`+withoutCredentials+` ORDER BY seq LIMIT $3`, user, cursor, limit)
	if err != nil {
		return nil, fail("sync", err)
	}
	for rows.Next() {
		var c SyncChange
		var g SyncGeneratedTranscript
		if err := rows.Scan(&c.Seq, &g.ID, &g.FeedURL, &g.GUID, &g.Language, &g.Model, &g.Size, &g.SHA256, &g.CreatedAt, &g.Removed, &g.UpdatedAt, &g.DeviceID, &g.Platform); err != nil {
			rows.Close()
			return nil, fail("sync", err)
		}
		c.GeneratedTranscript = &g
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, fail("sync", err)
	}

	sort.Slice(out, func(i, j int) bool { return out[i].Seq < out[j].Seq })
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}
