package storetest

import (
	"context"
	"time"

	"blackholecast/server/internal/store"
)

var _ store.ShareStore = (*Fake)(nil)

func (f *Fake) UpsertShare(_ context.Context, s store.Share, now time.Time) (store.Share, bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.Share{}, false, err
	}
	if f.shares == nil {
		f.shares = map[string]store.Share{}
	}
	identity := s.Identity()
	for code, old := range f.shares {
		if old.Identity() == identity {
			old.Title, old.PodcastTitle, old.ImageURL, old.Description, old.PodcastGUID = s.Title, s.PodcastTitle, s.ImageURL, s.Description, s.PodcastGUID
			old.UpdatedAt = now.UTC()
			f.shares[code] = old
			return old, false, nil
		}
	}
	if _, taken := f.shares[s.Code]; taken {
		return store.Share{}, false, store.ErrCodeTaken
	}
	s.CreatedAt, s.UpdatedAt = now.UTC(), now.UTC()
	f.shares[s.Code] = s
	return s, true, nil
}

func (f *Fake) GetShare(_ context.Context, code string) (store.Share, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.Share{}, err
	}
	s, ok := f.shares[code]
	if !ok {
		return store.Share{}, store.ErrNotFound
	}
	return s, nil
}

func (f *Fake) CountShares(context.Context) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	return len(f.shares), nil
}
