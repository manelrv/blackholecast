package store

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
)

// loginMailLockKey is the advisory lock that serialises every change of the
// login_mail_days counter: the check against the cap and the increment (a
// reservation that sends a mail), and the decrement of a void.
const loginMailLockKey = 5304_2203

// LoginMailDailyCap reads the stored cap; no row means the default.
func (p *Postgres) LoginMailDailyCap(ctx context.Context) (int, error) {
	n := DefaultLoginMailDailyCap
	err := p.pool.QueryRow(ctx, `SELECT daily_cap FROM login_mail_settings`).Scan(&n)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return 0, fail("login mail daily cap", err)
	}
	return n, nil
}

// SetLoginMailDailyCap upserts the single settings row. The range is checked
// here as well as by the column, so a bad value is a *ValidationError, not a
// database failure.
func (p *Postgres) SetLoginMailDailyCap(ctx context.Context, dailyCap int, now time.Time) error {
	if dailyCap < 1 || dailyCap > MaxLoginMailDailyCap {
		return invalid("dailyCap", fmt.Sprintf("must be between 1 and %d", MaxLoginMailDailyCap))
	}
	if _, err := p.pool.Exec(ctx, `INSERT INTO login_mail_settings (id, daily_cap, updated_at) VALUES (true, $1, $2)
		ON CONFLICT (id) DO UPDATE SET daily_cap = EXCLUDED.daily_cap, updated_at = EXCLUDED.updated_at`, dailyCap, now); err != nil {
		return fail("set login mail daily cap", err)
	}
	return nil
}

// CountLoginMailSince reads the counter of the UTC day that contains since.
func (p *Postgres) CountLoginMailSince(ctx context.Context, since time.Time) (int, error) {
	n := 0
	err := p.pool.QueryRow(ctx, `SELECT sent FROM login_mail_days WHERE day = $1`, ShareDay(since)).Scan(&n)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return 0, fail("count login mail", err)
	}
	return n, nil
}

// ClaimLoginMailAlert is one conditional upsert: it writes the day only when no
// later or equal day is stored for that kind, and the row count says who won.
func (p *Postgres) ClaimLoginMailAlert(ctx context.Context, kind string, day time.Time) (bool, error) {
	var query string
	switch kind {
	case LoginMailAlertWarn:
		query = `INSERT INTO login_mail_settings (id, warn_alert_day) VALUES (true, $1::date)
			ON CONFLICT (id) DO UPDATE SET warn_alert_day = EXCLUDED.warn_alert_day
			WHERE login_mail_settings.warn_alert_day IS NULL OR login_mail_settings.warn_alert_day < EXCLUDED.warn_alert_day`
	case LoginMailAlertCap:
		query = `INSERT INTO login_mail_settings (id, cap_alert_day) VALUES (true, $1::date)
			ON CONFLICT (id) DO UPDATE SET cap_alert_day = EXCLUDED.cap_alert_day
			WHERE login_mail_settings.cap_alert_day IS NULL OR login_mail_settings.cap_alert_day < EXCLUDED.cap_alert_day`
	default:
		return false, fmt.Errorf("store: unknown login mail alert %q", kind)
	}
	tag, err := p.pool.Exec(ctx, query, ShareDay(day))
	if err != nil {
		return false, fail("claim login mail alert", err)
	}
	return tag.RowsAffected() > 0, nil
}
