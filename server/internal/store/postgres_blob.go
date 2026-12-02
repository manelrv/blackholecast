package store

import (
	"context"
	"errors"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

var _ BlobStore = (*Postgres)(nil)

// Put stores the blob. In one transaction it takes the user row FOR NO KEY
// UPDATE, so the quota check and the write of one user's uploads serialize
// (syncs only take FOR KEY SHARE and do not wait; DeleteUser waits for the
// upload). A version already stored is returned as is, before any quota
// check: a retry is idempotent. Otherwise it checks the limits. The count quota counts transcripts (ids with
// a stored blob): another version of an id that already has one is a
// regeneration, not a new transcript. The byte quota counts every stored
// version, except that the live version of this id, the one a regeneration is
// about to replace, is not counted, so a replacement is judged by its size
// change. The replaced version stays until the cleanup that follows the sync of
// the new metadata, so the stored bytes can exceed MaxBytes meanwhile by the
// live versions being replaced.
func (p *Postgres) Put(ctx context.Context, in PutBlobParams) (bool, error) {
	var created bool
	err := p.inTx(ctx, "put blob", func(tx pgx.Tx) (bool, error) {
		var one int
		err := tx.QueryRow(ctx, "SELECT 1 FROM users WHERE id = $1 FOR NO KEY UPDATE", in.UserID).Scan(&one)
		if errors.Is(err, pgx.ErrNoRows) {
			return false, ErrNotFound
		}
		if err != nil {
			return false, fail("put blob", err)
		}
		// A version already stored is done: no quota check, no write.
		var stored bool
		if err := tx.QueryRow(ctx, "SELECT EXISTS (SELECT 1 FROM transcript_blobs WHERE user_id = $1 AND id = $2 AND sha256 = $3)",
			in.UserID, in.Blob.ID, in.Blob.SHA256).Scan(&stored); err != nil {
			return false, fail("put blob", err)
		}
		if stored {
			return true, nil
		}
		var others int
		var otherBytes int64
		if err := tx.QueryRow(ctx, `SELECT count(DISTINCT b.id) FILTER (WHERE b.id <> $2),
			coalesce(sum(b.size_gz) FILTER (WHERE NOT (b.id = $2 AND m.id IS NOT NULL)), 0)::bigint
			FROM transcript_blobs b
			LEFT JOIN sync_generated_transcripts m ON m.user_id = b.user_id AND m.id = b.id AND m.sha256 = b.sha256 AND NOT m.removed
			WHERE b.user_id = $1`,
			in.UserID, in.Blob.ID).Scan(&others, &otherBytes); err != nil {
			return false, fail("put blob", err)
		}
		if others+1 > in.Limits.MaxCount || otherBytes+int64(len(in.Blob.Body)) > in.Limits.MaxBytes {
			return false, ErrQuotaExceeded
		}
		if _, err := tx.Exec(ctx, `INSERT INTO transcript_blobs (user_id, id, body, size_raw, size_gz, sha256, created_at)
			VALUES ($1, $2, $3, $4, $5, $6, $7)`,
			in.UserID, in.Blob.ID, in.Blob.Body, in.Blob.SizeRaw, len(in.Blob.Body), in.Blob.SHA256, in.Now); err != nil {
			return false, fail("put blob", err)
		}
		created = true
		return true, nil
	})
	return created, err
}

// Get returns the version the current live metadata names.
func (p *Postgres) Get(ctx context.Context, userID, id string) (Blob, error) {
	b := Blob{ID: id}
	err := p.pool.QueryRow(ctx, `SELECT b.body, b.size_raw, b.sha256 FROM transcript_blobs b
		JOIN sync_generated_transcripts m ON m.user_id = b.user_id AND m.id = b.id AND m.sha256 = b.sha256 AND NOT m.removed
		WHERE b.user_id = $1 AND b.id = $2`, userID, id).Scan(&b.Body, &b.SizeRaw, &b.SHA256)
	if errors.Is(err, pgx.ErrNoRows) {
		return Blob{}, ErrNotFound
	}
	if err != nil {
		return Blob{}, fail("get blob", err)
	}
	return b, nil
}

func (p *Postgres) Delete(ctx context.Context, userID, id, exceptSHA256 string) error {
	if _, err := p.pool.Exec(ctx, "DELETE FROM transcript_blobs WHERE user_id = $1 AND id = $2 AND sha256 <> $3", userID, id, exceptSHA256); err != nil {
		return fail("delete blob", err)
	}
	return nil
}

// DeleteIfStale locks the ids' metadata rows FOR UPDATE in id order (the order
// Sync takes them in, so the two cannot deadlock; it never takes the user's
// cursor row), then deletes, in the same transaction, the versions the current
// metadata does not name as live that were created before olderThan, and every
// version of a tombstoned id. Each id is deleted under its own savepoint, in id
// order: an id that fails is rolled back alone, the others still go, and the
// call returns the failures joined once the transaction has committed.
func (p *Postgres) DeleteIfStale(ctx context.Context, userID string, ids []string, olderThan time.Time) error {
	ids = slices.Clone(ids)
	slices.Sort(ids)
	ids = slices.Compact(ids)
	if len(ids) == 0 {
		return nil
	}
	var failed []error
	err := p.inTx(ctx, "delete stale blobs", func(tx pgx.Tx) (bool, error) {
		if _, err := tx.Exec(ctx, "SELECT 1 FROM sync_generated_transcripts WHERE user_id = $1 AND id = ANY($2) ORDER BY id FOR UPDATE", userID, ids); err != nil {
			return false, fail("delete stale blobs", err)
		}
		for _, id := range ids {
			sp, err := tx.Begin(ctx) // a savepoint
			if err != nil {
				return false, fail("delete stale blobs", err)
			}
			if _, err := sp.Exec(ctx, `DELETE FROM transcript_blobs b WHERE b.user_id = $1 AND b.id = $2 AND NOT EXISTS (
				SELECT 1 FROM sync_generated_transcripts m
				WHERE m.user_id = b.user_id AND m.id = b.id AND NOT m.removed AND m.sha256 = b.sha256)
				AND (b.created_at < $3 OR EXISTS (
					SELECT 1 FROM sync_generated_transcripts m WHERE m.user_id = b.user_id AND m.id = b.id AND m.removed))`, userID, id, olderThan); err != nil {
				failed = append(failed, fail("delete stale blobs", err))
				if err := sp.Rollback(ctx); err != nil {
					return false, fail("delete stale blobs", err)
				}
				continue
			}
			if err := sp.Commit(ctx); err != nil {
				return false, fail("delete stale blobs", err)
			}
		}
		return true, nil
	})
	if err != nil {
		return err
	}
	return errors.Join(failed...)
}

func (p *Postgres) Usage(ctx context.Context, userID string) (BlobUsage, error) {
	var u BlobUsage
	if err := p.pool.QueryRow(ctx, "SELECT count(*), coalesce(sum(size_gz), 0)::bigint FROM transcript_blobs WHERE user_id = $1", userID).
		Scan(&u.Count, &u.Bytes); err != nil {
		return BlobUsage{}, fail("blob usage", err)
	}
	return u, nil
}

// PurgeOrphanBlobs deletes every blob version uploaded before olderThan that no
// live (not removed) transcript metadata with the same hash names, and returns
// how many it deleted. It is the net under the deletes that follow a sync: a
// crash between the sync and its cleanup, an upload for a deleted transcript, a
// loser's upload whose metadata never came. The grace period keeps the version
// a device uploads just before its metadata. Per user, in one transaction, it
// takes the user row FOR UPDATE, which waits for the syncs in flight (they hold
// it FOR KEY SHARE) and keeps new ones out until it commits, so metadata that
// commits concurrently is seen by the delete and its version stays.
func (p *Postgres) PurgeOrphanBlobs(ctx context.Context, olderThan time.Time) (int64, error) {
	rows, err := p.pool.Query(ctx, "SELECT DISTINCT user_id FROM transcript_blobs WHERE created_at < $1", olderThan)
	if err != nil {
		return 0, fail("purge blobs", err)
	}
	users, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return 0, fail("purge blobs", err)
	}
	var total int64
	for _, u := range users {
		err := p.inTx(ctx, "purge blobs", func(tx pgx.Tx) (bool, error) {
			var one int
			err := tx.QueryRow(ctx, "SELECT 1 FROM users WHERE id = $1 FOR UPDATE", u).Scan(&one)
			if errors.Is(err, pgx.ErrNoRows) {
				return false, nil // deleted meanwhile; its blobs went with it
			}
			if err != nil {
				return false, fail("purge blobs", err)
			}
			tag, err := tx.Exec(ctx, `DELETE FROM transcript_blobs b WHERE b.user_id = $1 AND b.created_at < $2 AND NOT EXISTS (
				SELECT 1 FROM sync_generated_transcripts t
				WHERE t.user_id = b.user_id AND t.id = b.id AND NOT t.removed AND t.sha256 = b.sha256)`, u, olderThan)
			if err != nil {
				return false, fail("purge blobs", err)
			}
			total += tag.RowsAffected()
			return true, nil
		})
		if err != nil {
			return total, err
		}
	}
	return total, nil
}
