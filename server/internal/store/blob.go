package store

import (
	"context"
	"errors"
	"time"
)

// OrphanBlobGrace is how long a blob may exist without live metadata that
// describes it before PurgeOrphanBlobs deletes it: long enough for a device that
// uploads first and syncs the metadata after (even from a queue it flushes when
// it is back online).
const OrphanBlobGrace = 24 * time.Hour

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
type BlobStore interface {
	// Put stores or replaces the blob with that ID and reports whether it was
	// new. A replacement counts only its net size against the quota.
	// Errors: ErrNotFound (no such user), ErrQuotaExceeded.
	Put(ctx context.Context, p PutBlobParams) (created bool, err error)
	// Get returns the blob; ErrNotFound when there is none.
	Get(ctx context.Context, userID, id string) (Blob, error)
	// Delete removes the blob unless its SHA-256 is exceptSHA256 (empty: always
	// remove it). A missing blob is not an error.
	Delete(ctx context.Context, userID, id, exceptSHA256 string) error
	// DeleteIfStale removes the blob unless the current metadata of that id is
	// live and names its SHA-256, decided at deletion time and serialized with
	// that metadata's writes, so a batched or delayed cleanup (see
	// SyncResult.StaleBlobs) never deletes a live blob. A missing blob is fine.
	DeleteIfStale(ctx context.Context, userID, id string) error
	// Usage reports what the user's blobs take.
	Usage(ctx context.Context, userID string) (BlobUsage, error)
}
