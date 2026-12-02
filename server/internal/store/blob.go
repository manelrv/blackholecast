package store

import (
	"context"
	"errors"
	"time"
)

// OrphanBlobGrace is how long a blob version may exist without live metadata that
// names it before PurgeOrphanBlobs deletes it: long enough for a device that
// uploads first and syncs the metadata after (even from a queue it flushes when
// it is back online).
const OrphanBlobGrace = 24 * time.Hour

// CleanupGrace is how long a non-live blob version is spared by the cleanup that
// follows a sync (DeleteIfStale): another device may have uploaded it just
// before its own metadata, and a cleanup for a different version must not
// remove it. Tombstoned transcripts ignore it. Older orphans are left to
// PurgeOrphanBlobs.
const CleanupGrace = 10 * time.Minute

// ErrQuotaExceeded is returned by BlobStore.Put when storing the blob would
// take the user over a limit; nothing is stored.
var ErrQuotaExceeded = errors.New("store: quota exceeded")

// Blob is the gzip-compressed WebVTT of one generated transcript (S9, S10).
// ID is the transcript id (the key within a user). SizeRaw is the length of the
// decompressed text and SHA256 its lower-case hex SHA-256; the caller verified
// both against Body. The store keeps Body opaque and never reads inside it.
type Blob struct {
	ID      string
	Body    []byte
	SizeRaw int64
	SHA256  string
}

// BlobLimits are the per-user quota Put enforces, in compressed bytes and
// number of blobs.
type BlobLimits struct {
	MaxBytes int64
	MaxCount int
}

// BlobUsage is what one user's blobs take.
type BlobUsage struct {
	Count int
	Bytes int64 // compressed
}

// PutBlobParams describes one Put. Now is the creation time kept with the blob.
type PutBlobParams struct {
	UserID string
	Blob   Blob
	Limits BlobLimits
	Now    time.Time
}

// BlobStore keeps transcript blobs per user, apart from the sync metadata so
// the bytes can move to object storage later without an API change (S10). The
// Postgres store implements it with a table.
//
// A transcript id can have several stored versions at once, one per SHA-256: an
// upload never replaces another version, because the upload happens before the
// metadata that decides (last writer wins) which version is the live one. Get
// serves the live version only; the others wait for their metadata or for the
// cleanup (DeleteIfStale after a sync, PurgeOrphanBlobs as the net).
type BlobStore interface {
	// Put stores the version (ID, SHA256) of a blob, leaving the other versions
	// of that ID alone, and reports whether the version was new; storing the same
	// version again is idempotent. The count quota counts transcripts (ids), so
	// another version of a stored id is a regeneration and adds none; the byte
	// quota counts every stored version except the live one of this id, which
	// the regeneration replaces.
	// Errors: ErrNotFound (no such user), ErrQuotaExceeded.
	Put(ctx context.Context, p PutBlobParams) (created bool, err error)
	// Get returns the live version: the blob whose SHA-256 is the one the
	// current, not removed, metadata of that id names. ErrNotFound when there is
	// no live metadata or its version is not stored.
	Get(ctx context.Context, userID, id string) (Blob, error)
	// Delete removes every version of the blob whose SHA-256 is not exceptSHA256
	// (empty: all of them). A missing blob is not an error.
	Delete(ctx context.Context, userID, id, exceptSHA256 string) error
	// DeleteIfStale removes, for each id, every stored version the current
	// metadata of that id does not name as live and that was created before
	// olderThan (callers pass now minus CleanupGrace); every version of an id
	// whose metadata is removed goes regardless of age. It runs in one
	// transaction that locks those metadata rows: decided at deletion time and
	// serialized with the metadata's writes (rows taken in id order, like Sync), so a
	// batched or delayed cleanup (see SyncResult.StaleBlobs) never deletes a live
	// version. An id whose deletion fails does not stop the others: the rest of
	// the batch is cleaned and the failures are returned. Missing blobs are fine.
	DeleteIfStale(ctx context.Context, userID string, ids []string, olderThan time.Time) error
	// Usage reports what all the user's stored versions take.
	Usage(ctx context.Context, userID string) (BlobUsage, error)
}
