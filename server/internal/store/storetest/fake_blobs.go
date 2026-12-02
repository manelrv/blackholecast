package storetest

import (
	"bytes"
	"context"
	"time"

	"blackholecast/server/internal/store"
)

var _ store.BlobStore = (*Fake)(nil)

// blobKey is one stored version: a transcript id and the SHA-256 of its text.
type blobKey struct{ id, sha string }

type fakeBlob struct {
	blob    store.Blob
	created time.Time
}

// live reports whether the current metadata of id names sha as a live version
// (the caller holds f.mu).
func (f *Fake) live(userID, id, sha string) bool {
	d := f.sync[userID]
	if d == nil {
		return false
	}
	m, ok := d.gts[id]
	return ok && !m.item.Removed && m.item.SHA256 == sha
}

// removed reports whether the metadata of id is a tombstone (the caller holds f.mu).
func (f *Fake) removed(userID, id string) bool {
	d := f.sync[userID]
	if d == nil {
		return false
	}
	m, ok := d.gts[id]
	return ok && m.item.Removed
}

func (f *Fake) Put(_ context.Context, p store.PutBlobParams) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return false, err
	}
	if _, ok := f.users[p.UserID]; !ok {
		return false, store.ErrNotFound
	}
	key := blobKey{p.Blob.ID, p.Blob.SHA256}
	if _, ok := f.blobs[p.UserID][key]; ok { // already stored: idempotent, no quota check, no write
		return false, nil
	}
	ids, bytesUsed := map[string]bool{}, int64(0)
	for k, b := range f.blobs[p.UserID] {
		if k.id != p.Blob.ID {
			ids[k.id] = true
		}
		// The live version of this id is the one a regeneration replaces.
		if !(k.id == p.Blob.ID && f.live(p.UserID, k.id, k.sha)) {
			bytesUsed += int64(len(b.blob.Body))
		}
	}
	if len(ids)+1 > p.Limits.MaxCount || bytesUsed+int64(len(p.Blob.Body)) > p.Limits.MaxBytes {
		return false, store.ErrQuotaExceeded
	}
	if f.blobs == nil {
		f.blobs = map[string]map[blobKey]fakeBlob{}
	}
	if f.blobs[p.UserID] == nil {
		f.blobs[p.UserID] = map[blobKey]fakeBlob{}
	}
	b := p.Blob
	b.Body = bytes.Clone(b.Body)
	f.blobs[p.UserID][key] = fakeBlob{blob: b, created: p.Now}
	return true, nil
}

func (f *Fake) Get(_ context.Context, userID, id string) (store.Blob, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.Blob{}, err
	}
	for k, b := range f.blobs[userID] {
		if k.id == id && f.live(userID, id, k.sha) {
			out := b.blob
			out.Body = bytes.Clone(out.Body)
			return out, nil
		}
	}
	return store.Blob{}, store.ErrNotFound
}

func (f *Fake) Delete(_ context.Context, userID, id, exceptSHA256 string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	for k := range f.blobs[userID] {
		if k.id == id && k.sha != exceptSHA256 {
			delete(f.blobs[userID], k)
		}
	}
	return nil
}

func (f *Fake) DeleteIfStale(_ context.Context, userID string, ids []string, olderThan time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	for _, id := range ids {
		for k := range f.blobs[userID] {
			if k.id == id && !f.live(userID, id, k.sha) && (f.blobs[userID][k].created.Before(olderThan) || f.removed(userID, id)) {
				delete(f.blobs[userID], k)
			}
		}
	}
	return nil
}

// PurgeOrphanBlobs mirrors the Postgres purge: versions uploaded before
// olderThan that no live metadata names.
func (f *Fake) PurgeOrphanBlobs(_ context.Context, olderThan time.Time) (int64, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	var n int64
	for u, m := range f.blobs {
		for k, b := range m {
			if b.created.Before(olderThan) && !f.live(u, k.id, k.sha) {
				delete(m, k)
				n++
			}
		}
	}
	return n, nil
}

func (f *Fake) Usage(_ context.Context, userID string) (store.BlobUsage, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.BlobUsage{}, err
	}
	var u store.BlobUsage
	for _, b := range f.blobs[userID] {
		u.Count++
		u.Bytes += int64(len(b.blob.Body))
	}
	return u, nil
}
