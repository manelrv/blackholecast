package storetest

import (
	"bytes"
	"context"

	"blackholecast/server/internal/store"
)

var _ store.BlobStore = (*Fake)(nil)

func (f *Fake) Put(_ context.Context, p store.PutBlobParams) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return false, err
	}
	if _, ok := f.users[p.UserID]; !ok {
		return false, store.ErrNotFound
	}
	count, bytesUsed := 0, int64(0)
	for id, b := range f.blobs[p.UserID] {
		if id != p.Blob.ID {
			count++
			bytesUsed += int64(len(b.Body))
		}
	}
	if count+1 > p.Limits.MaxCount || bytesUsed+int64(len(p.Blob.Body)) > p.Limits.MaxBytes {
		return false, store.ErrQuotaExceeded
	}
	if f.blobs == nil {
		f.blobs = map[string]map[string]store.Blob{}
	}
	if f.blobs[p.UserID] == nil {
		f.blobs[p.UserID] = map[string]store.Blob{}
	}
	_, existed := f.blobs[p.UserID][p.Blob.ID]
	b := p.Blob
	b.Body = bytes.Clone(b.Body)
	f.blobs[p.UserID][b.ID] = b
	return !existed, nil
}

func (f *Fake) Get(_ context.Context, userID, id string) (store.Blob, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.Blob{}, err
	}
	b, ok := f.blobs[userID][id]
	if !ok {
		return store.Blob{}, store.ErrNotFound
	}
	b.Body = bytes.Clone(b.Body)
	return b, nil
}

func (f *Fake) Delete(_ context.Context, userID, id, exceptSHA256 string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if b, ok := f.blobs[userID][id]; ok && b.SHA256 != exceptSHA256 {
		delete(f.blobs[userID], id)
	}
	return nil
}

func (f *Fake) DeleteIfStale(_ context.Context, userID, id string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	var m store.SyncGeneratedTranscript // zero (no metadata) names no blob
	if d := f.sync[userID]; d != nil {
		m = d.gts[id].item
	}
	if b, ok := f.blobs[userID][id]; ok && (m.Removed || m.SHA256 != b.SHA256) {
		delete(f.blobs[userID], id)
	}
	return nil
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
		u.Bytes += int64(len(b.Body))
	}
	return u, nil
}
