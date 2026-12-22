package store

import (
	"context"
	"errors"
	"fmt"
	"strconv"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

var _ ShareStore = (*Postgres)(nil)

const shareColumns = `code, kind, feed_url, episode_guid, podcast_guid, station_id, title, podcast_title, image_url, description, duration_seconds, tint, created_at, updated_at`

func scanShare(row pgx.Row) (Share, error) {
	var s Share
	var duration *int
	if err := row.Scan(&s.Code, &s.Kind, &s.FeedURL, &s.EpisodeGUID, &s.PodcastGUID, &s.StationID, &s.Title,
		&s.PodcastTitle, &s.ImageURL, &s.Description, &duration, &s.Tint, &s.CreatedAt, &s.UpdatedAt); err != nil {
		return Share{}, err
	}
	if duration != nil {
		s.DurationSeconds = *duration
	}
	s.CreatedAt, s.UpdatedAt = s.CreatedAt.UTC(), s.UpdatedAt.UTC()
	return s, nil
}

// shareCapLockKey is the advisory lock that serialises capped creations and
// takedowns (the count and the insert must not interleave with each other or
// with a delete of a record the insert's snapshot still sees).
const shareCapLockKey = 5304_2202

// UpsertShare is one statement (the NOT EXISTS below is part of it): a new identity inserts, a known one refreshes
// the metadata and keeps its code and creation time (xmax is 0 only on a
// fresh insert). A code that belongs to another item violates the primary
// key, not the identity hash's unique index, which is how ErrCodeTaken is told
// apart. A code in share_takedowns is never issued again: the insert selects
// no row for it, unless the identity is already stored (a refresh keeps its
// own code and never uses the proposed one), and that answers ErrCodeTaken too.
// It applies no daily cap.
func (p *Postgres) UpsertShare(ctx context.Context, s Share, now time.Time) (Share, bool, error) {
	return p.upsertShare(ctx, p.pool, s, now, false)
}

// UpsertShareCapped is UpsertShare with the daily cap in the same statement: a
// new identity is inserted only when fewer than the cap records were created
// since UTC midnight. The statement runs in a transaction that first takes an
// advisory lock, so a creation that waits for the lock sees every record the
// ones before it committed (READ COMMITTED re-reads per statement): at most
// "cap" records are created per day, however many callers race, in this
// process or another. The lock is held for one short statement; creating is
// already limited per client IP.
func (p *Postgres) UpsertShareCapped(ctx context.Context, s Share, now time.Time) (Share, bool, error) {
	var out Share
	var created bool
	err := p.inTx(ctx, "upsert share", func(tx pgx.Tx) (bool, error) {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock($1)`, shareCapLockKey); err != nil {
			return false, fail("upsert share", err)
		}
		var err error
		out, created, err = p.upsertShare(ctx, tx, s, now, true)
		return err == nil, err
	})
	if err != nil {
		return Share{}, false, err
	}
	return out, created, nil
}

type shareQuerier interface {
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

func (p *Postgres) upsertShare(ctx context.Context, q shareQuerier, s Share, now time.Time, capped bool) (Share, bool, error) {
	var created bool
	row := q.QueryRow(ctx, `INSERT INTO shares (code, identity_hash, kind, feed_url, episode_guid, podcast_guid, station_id,
			title, podcast_title, image_url, description, duration_seconds, created_at, updated_at)
		SELECT $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, NULLIF($12, 0), $13::timestamptz, $13::timestamptz
		WHERE (NOT EXISTS (SELECT 1 FROM share_takedowns WHERE code = $1)
			OR EXISTS (SELECT 1 FROM shares WHERE identity_hash = $2))
			AND (NOT $14::boolean OR EXISTS (SELECT 1 FROM shares WHERE identity_hash = $2)
				OR (SELECT count(*) FROM shares WHERE created_at >= $15::timestamptz)
					< COALESCE((SELECT daily_cap FROM share_settings), `+strconv.Itoa(DefaultShareDailyCap)+`))
		ON CONFLICT (identity_hash) DO UPDATE SET title = EXCLUDED.title, podcast_title = EXCLUDED.podcast_title,
			tint = CASE WHEN shares.image_url = EXCLUDED.image_url THEN shares.tint END,
			image_url = EXCLUDED.image_url, description = EXCLUDED.description, podcast_guid = EXCLUDED.podcast_guid,
			duration_seconds = COALESCE(EXCLUDED.duration_seconds, shares.duration_seconds),
			updated_at = EXCLUDED.updated_at
		RETURNING `+shareColumns+`, (xmax = 0)`,
		s.Code, s.IdentityHash(), s.Kind, s.FeedURL, s.EpisodeGUID, s.PodcastGUID, s.StationID,
		s.Title, s.PodcastTitle, s.ImageURL, s.Description, s.DurationSeconds, now, capped, ShareDay(now))
	var out Share
	var duration *int
	err := row.Scan(&out.Code, &out.Kind, &out.FeedURL, &out.EpisodeGUID, &out.PodcastGUID, &out.StationID, &out.Title,
		&out.PodcastTitle, &out.ImageURL, &out.Description, &duration, &out.Tint, &out.CreatedAt, &out.UpdatedAt, &created)
	if errors.Is(err, pgx.ErrNoRows) {
		// No row: the proposed code was taken down, or (capped) the cap is
		// reached. A taken-down code is told first, so the caller retries
		// with another code before the cap is reported.
		var gone bool
		if err := q.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM share_takedowns WHERE code = $1)`, s.Code).Scan(&gone); err != nil {
			return Share{}, false, fail("upsert share", err)
		}
		if gone || !capped {
			return Share{}, false, ErrCodeTaken
		}
		return Share{}, false, ErrShareCapReached
	}
	var pg *pgconn.PgError
	if errors.As(err, &pg) && pg.Code == "23505" && pg.ConstraintName == "shares_pkey" {
		return Share{}, false, ErrCodeTaken
	}
	if err != nil {
		return Share{}, false, fail("upsert share", err)
	}
	if duration != nil {
		out.DurationSeconds = *duration
	}
	out.CreatedAt, out.UpdatedAt = out.CreatedAt.UTC(), out.UpdatedAt.UTC()
	return out, created, nil
}

// ShareDailyCap reads the stored cap; no row means the default.
func (p *Postgres) ShareDailyCap(ctx context.Context) (int, error) {
	n := DefaultShareDailyCap
	err := p.pool.QueryRow(ctx, `SELECT daily_cap FROM share_settings`).Scan(&n)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return 0, fail("share daily cap", err)
	}
	return n, nil
}

// SetShareDailyCap upserts the single settings row. The range is checked here
// as well as by the column, so a bad value is a *ValidationError, not a
// database failure.
func (p *Postgres) SetShareDailyCap(ctx context.Context, dailyCap int, now time.Time) error {
	if dailyCap < 1 || dailyCap > MaxShareDailyCap {
		return invalid("dailyCap", fmt.Sprintf("must be between 1 and %d", MaxShareDailyCap))
	}
	if _, err := p.pool.Exec(ctx, `INSERT INTO share_settings (id, daily_cap, updated_at) VALUES (true, $1, $2)
		ON CONFLICT (id) DO UPDATE SET daily_cap = EXCLUDED.daily_cap, updated_at = EXCLUDED.updated_at`, dailyCap, now); err != nil {
		return fail("set share daily cap", err)
	}
	return nil
}

// CountSharesCreatedSince counts with the created_at index.
func (p *Postgres) CountSharesCreatedSince(ctx context.Context, since time.Time) (int, error) {
	var n int
	if err := p.pool.QueryRow(ctx, `SELECT count(*) FROM shares WHERE created_at >= $1`, since).Scan(&n); err != nil {
		return 0, fail("count shares since", err)
	}
	return n, nil
}

// ClaimShareCapAlert is one conditional upsert: it writes the day only when no
// later or equal day is stored, and the row count says who won.
func (p *Postgres) ClaimShareCapAlert(ctx context.Context, day time.Time) (bool, error) {
	tag, err := p.pool.Exec(ctx, `INSERT INTO share_settings (id, cap_alert_day) VALUES (true, $1::date)
		ON CONFLICT (id) DO UPDATE SET cap_alert_day = EXCLUDED.cap_alert_day
		WHERE share_settings.cap_alert_day IS NULL OR share_settings.cap_alert_day < EXCLUDED.cap_alert_day`, ShareDay(day))
	if err != nil {
		return false, fail("claim share cap alert", err)
	}
	return tag.RowsAffected() > 0, nil
}

// SetShareTint stores the cover's colour bucket in one conditional statement:
// the record must still have the cover the bucket was computed from, and a
// different bucket. The range is checked here as well as by the column, so a
// bad bucket is an error, not a database failure.
func (p *Postgres) SetShareTint(ctx context.Context, code, imageURL string, tint int) (bool, error) {
	if tint < 0 || tint > 11 {
		return false, errors.New("store: share tint out of range")
	}
	tag, err := p.pool.Exec(ctx, `UPDATE shares SET tint = $2 WHERE code = $1 AND image_url = $3 AND tint IS DISTINCT FROM $2`,
		code, tint, imageURL)
	if err != nil {
		return false, fail("set share tint", err)
	}
	return tag.RowsAffected() > 0, nil
}

// TakeDownShare deletes the record and writes the tombstone in one statement,
// so both happen or neither. No row deleted means there is no such record
// (unknown, or already taken down) and nothing is written.
func (p *Postgres) TakeDownShare(ctx context.Context, code string, now time.Time) error {
	return p.inTx(ctx, "take down share", func(tx pgx.Tx) (bool, error) {
		err := takeDownShare(ctx, tx, code, now)
		return err == nil, err
	})
}

// takeDownShare is the body of TakeDownShare on an open transaction. It takes
// the capped creations' advisory lock first: without it a capped refresh of
// the same item could start while the delete is uncommitted, see the old
// record in its snapshot (so skip the cap), and insert a new one once the
// delete commits. Either order now serialises: a takedown that waits deletes
// what the creation committed, and a creation that waits starts its statement
// after the takedown committed and counts and checks the identity afresh.
func takeDownShare(ctx context.Context, tx pgx.Tx, code string, now time.Time) error {
	if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock($1)`, shareCapLockKey); err != nil {
		return fail("take down share", err)
	}
	tag, err := tx.Exec(ctx, `WITH gone AS (DELETE FROM shares WHERE code = $1 RETURNING code)
		INSERT INTO share_takedowns (code, taken_down_at) SELECT code, $2 FROM gone`, code, now)
	if err != nil {
		return fail("take down share", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return nil
}

func (p *Postgres) GetShare(ctx context.Context, code string) (Share, error) {
	s, err := scanShare(p.pool.QueryRow(ctx, `SELECT `+shareColumns+` FROM shares WHERE code = $1`, code))
	if errors.Is(err, pgx.ErrNoRows) {
		var gone bool
		if err := p.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM share_takedowns WHERE code = $1)`, code).Scan(&gone); err != nil {
			return Share{}, fail("get share", err)
		}
		if gone {
			return Share{}, ErrShareGone
		}
		return Share{}, ErrNotFound
	}
	if err != nil {
		return Share{}, fail("get share", err)
	}
	return s, nil
}

// CountShares is the number of stored records (the daily report's total).
func (p *Postgres) CountShares(ctx context.Context) (int, error) {
	var n int
	if err := p.pool.QueryRow(ctx, `SELECT count(*) FROM shares`).Scan(&n); err != nil {
		return 0, fail("count shares", err)
	}
	return n, nil
}

// ListSharesCreatedSince is the daily report's "shared today" list.
func (p *Postgres) ListSharesCreatedSince(ctx context.Context, since time.Time, limit int) ([]Share, error) {
	if limit <= 0 {
		return nil, nil
	}
	rows, err := p.pool.Query(ctx, `SELECT `+shareColumns+` FROM shares WHERE created_at >= $1
		ORDER BY created_at DESC, code LIMIT $2`, since, limit)
	if err != nil {
		return nil, fail("list shares", err)
	}
	defer rows.Close()
	var out []Share
	for rows.Next() {
		s, err := scanShare(rows)
		if err != nil {
			return nil, fail("list shares", err)
		}
		out = append(out, s)
	}
	if err := rows.Err(); err != nil {
		return nil, fail("list shares", err)
	}
	return out, nil
}
