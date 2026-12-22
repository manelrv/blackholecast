package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

var _ MinBuildStore = (*Postgres)(nil)

func (p *Postgres) BuildLimits(ctx context.Context) (map[string]BuildLimit, error) {
	rows, err := p.pool.Query(ctx, `SELECT platform, min_build, highest_seen, min_set_at FROM app_build_limits`)
	if err != nil {
		return nil, fail("build limits", err)
	}
	defer rows.Close()
	out := map[string]BuildLimit{}
	for rows.Next() {
		var (
			platform string
			l        BuildLimit
			setAt    *time.Time
		)
		if err := rows.Scan(&platform, &l.MinBuild, &l.HighestSeen, &setAt); err != nil {
			return nil, fail("build limits", err)
		}
		if setAt != nil {
			l.MinSetAt = setAt.UTC()
		}
		out[platform] = l
	}
	if err := rows.Err(); err != nil {
		return nil, fail("build limits", err)
	}
	return out, nil
}

func (p *Postgres) SetMinBuild(ctx context.Context, platform string, minBuild int, now time.Time) error {
	if err := validBuildInput(platform, "minBuild", minBuild, 0); err != nil {
		return err
	}
	return p.inTx(ctx, "set min build", func(tx pgx.Tx) (bool, error) {
		seen := 0
		err := tx.QueryRow(ctx, `SELECT highest_seen FROM app_build_limits WHERE platform = $1 FOR UPDATE`, platform).Scan(&seen)
		if errors.Is(err, pgx.ErrNoRows) {
			// Nothing seen yet: only "no minimum" is allowed, and there is
			// nothing to remove.
			if minBuild > 0 {
				return false, &MinBuildAboveSeenError{}
			}
			return false, nil
		}
		if err != nil {
			return false, fail("set min build", err)
		}
		if minBuild > seen {
			return false, &MinBuildAboveSeenError{HighestSeen: seen}
		}
		if _, err := tx.Exec(ctx, `UPDATE app_build_limits SET min_build = $2, min_set_at = $3 WHERE platform = $1`,
			platform, minBuild, now); err != nil {
			return false, fail("set min build", err)
		}
		return true, nil
	})
}

func (p *Postgres) RaiseHighestBuild(ctx context.Context, platform string, build int, now time.Time) error {
	if err := validBuildInput(platform, "build", build, 1); err != nil {
		return err
	}
	if _, err := p.pool.Exec(ctx, `INSERT INTO app_build_limits (platform, highest_seen) VALUES ($1, $2)
		ON CONFLICT (platform) DO UPDATE SET highest_seen = EXCLUDED.highest_seen
		WHERE app_build_limits.highest_seen < EXCLUDED.highest_seen`, platform, build); err != nil {
		return fail("raise highest build", err)
	}
	return nil
}
