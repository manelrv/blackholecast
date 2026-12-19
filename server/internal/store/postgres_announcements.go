package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

var _ AnnouncementStore = (*Postgres)(nil)

const announcementColumns = `id, kind, critical, starts_at, ends_at, title_en, body_en, title_es, body_es, title_ca, body_ca,
	link, platforms, min_build, max_build, languages, created_at, updated_at`

func scanAnnouncement(row pgx.Row) (Announcement, error) {
	var (
		a      Announcement
		es, ca [2]*string
	)
	if err := row.Scan(&a.ID, &a.Kind, &a.Critical, &a.StartsAt, &a.EndsAt, &a.Texts.EN.Title, &a.Texts.EN.Body,
		&es[0], &es[1], &ca[0], &ca[1], &a.Link, &a.Platforms, &a.MinBuild, &a.MaxBuild, &a.Languages,
		&a.CreatedAt, &a.UpdatedAt); err != nil {
		return Announcement{}, err
	}
	if es[0] != nil && es[1] != nil {
		a.Texts.ES = &Text{Title: *es[0], Body: *es[1]}
	}
	if ca[0] != nil && ca[1] != nil {
		a.Texts.CA = &Text{Title: *ca[0], Body: *ca[1]}
	}
	a.StartsAt, a.EndsAt = a.StartsAt.UTC(), a.EndsAt.UTC()
	a.CreatedAt, a.UpdatedAt = a.CreatedAt.UTC(), a.UpdatedAt.UTC()
	if a.Platforms == nil {
		a.Platforms = []string{}
	}
	if a.Languages == nil {
		a.Languages = []string{}
	}
	return a, nil
}

func (p *Postgres) queryAnnouncements(ctx context.Context, op, sql string, args ...any) ([]Announcement, error) {
	rows, err := p.pool.Query(ctx, sql, args...)
	if err != nil {
		return nil, fail(op, err)
	}
	defer rows.Close()
	out := []Announcement{}
	for rows.Next() {
		a, err := scanAnnouncement(rows)
		if err != nil {
			return nil, fail(op, err)
		}
		out = append(out, a)
	}
	if err := rows.Err(); err != nil {
		return nil, fail(op, err)
	}
	return out, nil
}

// ListCurrentAnnouncements: the same rule as Announcement.Current, in SQL.
func (p *Postgres) ListCurrentAnnouncements(ctx context.Context, now time.Time, q AnnouncementQuery) ([]Announcement, error) {
	return p.queryAnnouncements(ctx, "list current announcements", `SELECT `+announcementColumns+` FROM admin.announcements
		WHERE starts_at <= $1 AND $1 < ends_at
		  AND (cardinality(platforms) = 0 OR $2::text = ANY (platforms))
		  AND ((min_build IS NULL AND max_build IS NULL)
		       OR ($3::int >= 1 AND (min_build IS NULL OR min_build <= $3::int) AND (max_build IS NULL OR $3::int <= max_build)))
		  AND (cardinality(languages) = 0 OR $4::text = ANY (languages))
		ORDER BY critical DESC, starts_at DESC, id`, now, q.Platform, q.Build, q.Lang)
}

func (p *Postgres) ListAnnouncements(ctx context.Context) ([]Announcement, error) {
	return p.queryAnnouncements(ctx, "list announcements",
		`SELECT `+announcementColumns+` FROM admin.announcements ORDER BY starts_at DESC, id`)
}

func (p *Postgres) GetAnnouncement(ctx context.Context, id string) (Announcement, error) {
	a, err := scanAnnouncement(p.pool.QueryRow(ctx, `SELECT `+announcementColumns+` FROM admin.announcements WHERE id = $1`, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return Announcement{}, ErrNotFound
	}
	if err != nil {
		return Announcement{}, fail("get announcement", err)
	}
	return a, nil
}

// announcementArgs are the columns after id, in the order the statements below
// use them ($2 onward).
func announcementArgs(a Announcement) []any {
	var esT, esB, caT, caB *string
	if a.Texts.ES != nil {
		esT, esB = &a.Texts.ES.Title, &a.Texts.ES.Body
	}
	if a.Texts.CA != nil {
		caT, caB = &a.Texts.CA.Title, &a.Texts.CA.Body
	}
	platforms, languages := a.Platforms, a.Languages
	if platforms == nil {
		platforms = []string{}
	}
	if languages == nil {
		languages = []string{}
	}
	return []any{a.ID, a.Kind, a.Critical, a.StartsAt, a.EndsAt, a.Texts.EN.Title, a.Texts.EN.Body, esT, esB, caT, caB,
		a.Link, platforms, a.MinBuild, a.MaxBuild, languages}
}

func (p *Postgres) CreateAnnouncement(ctx context.Context, a Announcement, now time.Time) error {
	if err := a.Validate(); err != nil {
		return err
	}
	_, err := p.pool.Exec(ctx, `INSERT INTO admin.announcements (`+announcementColumns+`)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $17)`,
		append(announcementArgs(a), now)...)
	var pg *pgconn.PgError
	if errors.As(err, &pg) && pg.Code == "23505" { // unique_violation: the id is taken
		return ErrAlreadyExists
	}
	if err != nil {
		return fail("create announcement", err)
	}
	return nil
}

func (p *Postgres) UpdateAnnouncement(ctx context.Context, a Announcement, now time.Time) error {
	if err := a.Validate(); err != nil {
		return err
	}
	tag, err := p.pool.Exec(ctx, `UPDATE admin.announcements SET kind = $2, critical = $3, starts_at = $4, ends_at = $5,
		title_en = $6, body_en = $7, title_es = $8, body_es = $9, title_ca = $10, body_ca = $11, link = $12,
		platforms = $13, min_build = $14, max_build = $15, languages = $16, updated_at = $17 WHERE id = $1`,
		append(announcementArgs(a), now)...)
	if err != nil {
		return fail("update announcement", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return nil
}

func (p *Postgres) DeleteAnnouncement(ctx context.Context, id string) error {
	tag, err := p.pool.Exec(ctx, `DELETE FROM admin.announcements WHERE id = $1`, id)
	if err != nil {
		return fail("delete announcement", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return nil
}
