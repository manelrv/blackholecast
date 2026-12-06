package httpapi

import (
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"strconv"
	"time"

	"blackholecast/server/internal/store"
)

// maxTranscriptRawBytes is the largest decompressed transcript (the client cap,
// S10): the upload is inflated with this hard limit, so a gzip bomb is refused
// without being inflated.
const maxTranscriptRawBytes = 5 << 20

// TranscriptLimits are the per-transcript and per-user limits of the transcript
// blobs (S10), in compressed bytes: MaxBytes one upload, QuotaBytes and
// QuotaCount what one user may keep.
type TranscriptLimits struct {
	MaxBytes   int64
	QuotaBytes int64
	QuotaCount int
}

// DefaultTranscriptLimits are conservative, for a small server: 1 MiB per
// transcript, 100 MiB and 1000 transcripts per user.
func DefaultTranscriptLimits() TranscriptLimits {
	return TranscriptLimits{MaxBytes: 1 << 20, QuotaBytes: 100 << 20, QuotaCount: 1000}
}

// WithTranscripts enables PUT and GET /v1/transcripts/{id}, storing the blobs in
// b. Without it they answer 503 transcripts_unavailable (the metadata kind of
// POST /v1/sync works either way).
func WithTranscripts(b store.BlobStore) Option { return func(c *config) { c.blobs = b } }

// WithTranscriptLimits sets the transcript limits (default DefaultTranscriptLimits).
func WithTranscriptLimits(l TranscriptLimits) Option { return func(c *config) { c.transcripts = l } }

// defaultBlobCleanupTimeout bounds the whole blob cleanup after one sync.
const defaultBlobCleanupTimeout = 10 * time.Second

// WithBlobCleanupTimeout sets how long the cleanup of stale transcript blobs
// after a sync may take in total (default 10 s); the sync response never waits
// longer, and what the cleanup did not finish is left to the orphan purge.
func WithBlobCleanupTimeout(d time.Duration) Option { return func(c *config) { c.cleanupTime = d } }

// transcriptsAvailable answers 503 transcripts_unavailable when no blob store is configured.
func (a *accounts) transcriptsAvailable(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if a.cfg.blobs == nil {
			writeError(w, http.StatusServiceUnavailable, "transcripts_unavailable", "transcript storage is not configured on this server")
			return
		}
		next(w, r)
	}
}

// validHex64 is exactly 64 lower-case hexadecimal characters: a transcript id
// or a SHA-256.
func validHex64(s string) bool {
	if len(s) != 64 {
		return false
	}
	for i := 0; i < len(s); i++ {
		if c := s[i]; (c < '0' || c > '9') && (c < 'a' || c > 'f') {
			return false
		}
	}
	return true
}

func writeTooLarge(w http.ResponseWriter, msg string) {
	writeError(w, http.StatusRequestEntityTooLarge, "payload_too_large", msg)
}

var errNotGzip = errors.New("not a gzip stream")

// inflate returns the SHA-256 (lower-case hex) and length of the decompressed
// body, reading at most limit+1 bytes of it: n > limit means the body inflates
// past the limit, and nothing more is read.
func inflate(body []byte, limit int64) (sum string, n int64, err error) {
	zr, err := gzip.NewReader(bytes.NewReader(body))
	if err != nil {
		return "", 0, errNotGzip
	}
	h := sha256.New()
	n, err = io.Copy(h, io.LimitReader(zr, limit+1))
	if err != nil {
		return "", 0, errNotGzip
	}
	return hex.EncodeToString(h.Sum(nil)), n, nil
}

// putTranscript stores the gzip WebVTT of a transcript. The body is verified
// before anything is stored: at most MaxBytes compressed, a valid gzip stream
// of at most 5 MiB decompressed, whose SHA-256 is the X-Sha256 header. Neither
// the body nor the id is logged beyond a short prefix.
func (a *accounts) putTranscript(w http.ResponseWriter, r *http.Request, s store.Session) {
	id := r.PathValue("id")
	if !validHex64(id) {
		badRequest(w, "id must be 64 lower-case hexadecimal characters")
		return
	}
	hashes := r.Header.Values("X-Sha256")
	if len(hashes) != 1 || !validHex64(hashes[0]) {
		badRequest(w, "X-Sha256 must be the lower-case hexadecimal SHA-256 of the decompressed body")
		return
	}
	lim := a.cfg.transcripts
	tooBig := "the compressed body must be at most " + strconv.FormatInt(lim.MaxBytes, 10) + " bytes"
	if r.ContentLength > lim.MaxBytes {
		writeTooLarge(w, tooBig)
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, lim.MaxBytes))
	var tooLarge *http.MaxBytesError
	switch {
	case errors.As(err, &tooLarge):
		writeTooLarge(w, tooBig)
		return
	case err != nil:
		badRequest(w, "the body could not be read")
		return
	}
	sum, rawSize, err := inflate(body, maxTranscriptRawBytes)
	switch {
	case err != nil:
		badRequest(w, "the body must be a gzip stream")
		return
	case rawSize > maxTranscriptRawBytes:
		writeTooLarge(w, "the decompressed body must be at most 5242880 bytes")
		return
	case sum != hashes[0]:
		badRequest(w, "X-Sha256 does not match the decompressed body")
		return
	}
	created, err := a.cfg.blobs.Put(r.Context(), store.PutBlobParams{
		UserID: s.UserID, Blob: store.Blob{ID: id, Body: body, SizeRaw: rawSize, SHA256: sum},
		Limits: store.BlobLimits{MaxBytes: lim.QuotaBytes, MaxCount: lim.QuotaCount}, Now: a.cfg.now(),
	})
	switch {
	case errors.Is(err, store.ErrQuotaExceeded):
		writeError(w, http.StatusRequestEntityTooLarge, "quota_exceeded", "transcript storage quota exceeded")
	case errors.Is(err, store.ErrNotFound): // the account was deleted meanwhile
		writeError(w, http.StatusUnauthorized, "unauthorized", "missing or invalid access token")
	case err != nil:
		a.internal(w, r, "put transcript")
	default:
		a.cfg.logger.Debug("transcript stored", "id", id[:8], "gzip_bytes", len(body), "raw_bytes", rawSize, "sha256", sum[:8])
		if created {
			w.WriteHeader(http.StatusCreated)
		} else {
			w.WriteHeader(http.StatusNoContent)
		}
	}
}

// getTranscript returns the live version's stored gzip bytes as they are (no Content-Encoding,
// so clients do not inflate them behind the caller's back), with the SHA-256 of
// the decompressed text in X-Sha256. The live version is the one the current
// metadata names; without live metadata, or when that version is not stored
// yet, it is 404.
func (a *accounts) getTranscript(w http.ResponseWriter, r *http.Request, s store.Session) {
	id := r.PathValue("id")
	if !validHex64(id) {
		badRequest(w, "id must be 64 lower-case hexadecimal characters")
		return
	}
	b, err := a.cfg.blobs.Get(r.Context(), s.UserID, id)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeError(w, http.StatusNotFound, "not_found", "no such transcript")
	case err != nil:
		a.internal(w, r, "get transcript")
	default:
		h := w.Header()
		h.Set("Content-Type", "application/octet-stream")
		h.Set("Content-Length", strconv.Itoa(len(b.Body)))
		h.Set("X-Sha256", b.SHA256)
		h.Set("Cache-Control", "no-store")
		_, _ = w.Write(b.Body)
	}
}

// deleteStaleBlobs asks the store, in one call, to drop every stored version of
// each generated-transcript id a sync stored that the current metadata does not
// name as live (a tombstone, or another hash); the store decides from the
// current metadata, so a batched or late cleanup never removes the live
// version. The sync is already committed, so the call is bounded by the cleanup
// timeout and a failure is only logged once, as a fixed line; the orphan purge
// catches what is left.
func (a *accounts) deleteStaleBlobs(r *http.Request, userID string, ids []string) {
	if a.cfg.blobs == nil || len(ids) == 0 {
		return
	}
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), a.cfg.cleanupTime)
	defer cancel()
	if err := a.cfg.blobs.DeleteIfStale(ctx, userID, ids, a.cfg.now().Add(-store.CleanupGrace)); err != nil {
		a.cfg.stats.StoreError("delete stale transcript")
		a.cfg.logger.Error("store operation failed", "op", "delete stale transcript")
	}
}
