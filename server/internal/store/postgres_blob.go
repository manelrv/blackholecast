package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

var _ BlobStore = (*Postgres)(nil)

// Put stores the blob. In one transaction it takes the user row FOR NO KEY
// UPDATE, so the quota check and the write of one user's uploads serialize
// (syncs only take FOR KEY SHARE and do not wait; DeleteUser waits for the
// upload), then counts the user's other blobs against the limits.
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
		var others int
		var otherBytes int64
		if err := tx.QueryRow(ctx, "SELECT count(*), coalesce(sum(size_gz), 0)::bigint FROM transcript_blobs WHERE user_id = $1 AND id <> $2",
			in.UserID, in.Blob.ID).Scan(&others, &otherBytes); err != nil {
			return false, fail("put blob", err)
		}
		if others+1 > in.Limits.MaxCount || otherBytes+int64(len(in.Blob.Body)) > in.Limits.MaxBytes {
			return false, ErrQuotaExceeded
		}
		// xmax is 0 for a row that was inserted, not updated.
		if err := tx.QueryRow(ctx, `INSERT INTO transcript_blobs (user_id, id, body, size_raw, size_gz, sha256, created_at)
			VALUES ($1, $2, $3, $4, $5, $6, $7)
			ON CONFLICT (user_id, id) DO UPDATE SET body = EXCLUDED.body, size_raw = EXCLUDED.size_raw, size_gz = EXCLUDED.size_gz,
			  sha256 = EXCLUDED.sha256, created_at = EXCLUDED.created_at
			RETURNING xmax = 0`,
			in.UserID, in.Blob.ID, in.Blob.Body, in.Blob.SizeRaw, len(in.Blob.Body), in.Blob.SHA256, in.Now).Scan(&created); err != nil {
			return false, fail("put blob", err)
		}
		return true, nil
	})
	return created, err
}

func (p *Postgres) Get(ctx context.Context, userID, id string) (Blob, error) {
	b := Blob{ID: id}
	err := p.pool.QueryRow(ctx, "SELECT body, size_raw, sha256 FROM transcript_blobs WHERE user_id = $1 AND id = $2", userID, id).
		Scan(&b.Body, &b.SizeRaw, &b.SHA256)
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

// DeleteIfStale locks the id's metadata row FOR UPDATE (a sync rewriting it
// commits first or waits), then deletes unless the current metadata names the blob.
func (p *Postgres) DeleteIfStale(ctx context.Context, userID, id string) error {
	return p.inTx(ctx, "delete stale blob", func(tx pgx.Tx) (bool, error) {
		if _, err := tx.Exec(ctx, "SELECT 1 FROM sync_generated_transcripts WHERE user_id = $1 AND id = $2 FOR UPDATE", userID, id); err != nil {
			return false, fail("delete stale blob", err)
		}
		if _, err := tx.Exec(ctx, `DELETE FROM transcript_blobs b WHERE b.user_id = $1 AND b.id = $2 AND NOT EXISTS (
			SELECT 1 FROM sync_generated_transcripts m
			WHERE m.user_id = b.user_id AND m.id = b.id AND NOT m.removed AND m.sha256 = b.sha256)`, userID, id); err != nil {
			return false, fail("delete stale blob", err)
		}
		return true, nil
	})
}

func (p *Postgres) Usage(ctx context.Context, userID string) (BlobUsage, error) {
	var u BlobUsage
	if err := p.pool.QueryRow(ctx, "SELECT count(*), coalesce(sum(size_gz), 0)::bigint FROM transcript_blobs WHERE user_id = $1", userID).
		Scan(&u.Count, &u.Bytes); err != nil {
		return BlobUsage{}, fail("blob usage", err)
	}
	return u, nil
}

// PurgeOrphanBlobs deletes every blob uploaded before olderThan that no live
// (not removed) transcript metadata with the same hash describes, and returns
// how many it deleted. It is the net under the deletes that follow a sync: a
// crash between the sync and its blob delete, an upload for a deleted
// transcript, or an upload whose metadata never came. The grace period keeps
// the blob a device uploads just before its metadata.
func (p *Postgres) PurgeOrphanBlobs(ctx context.Context, olderThan time.Time) (int64, error) {
	tag, err := p.pool.Exec(ctx, `DELETE FROM transcript_blobs b WHERE b.created_at < $1 AND NOT EXISTS (
		SELECT 1 FROM sync_generated_transcripts t
		WHERE t.user_id = b.user_id AND t.id = b.id AND NOT t.removed AND t.sha256 = b.sha256)`, olderThan)
	if err != nil {
		return 0, fail("purge blobs", err)
	}
	return tag.RowsAffected(), nil
}
