package storetest

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"time"

	"blackholecast/server/internal/store"
)

var _ store.ShareStore = (*Fake)(nil)

func (f *Fake) UpsertShare(_ context.Context, s store.Share, now time.Time) (store.Share, bool, error) {
	return f.upsertShare(s, now, false)
}

func (f *Fake) UpsertShareCapped(_ context.Context, s store.Share, now time.Time) (store.Share, bool, error) {
	return f.upsertShare(s, now, true)
}

func (f *Fake) upsertShare(s store.Share, now time.Time, capped bool) (store.Share, bool, error) {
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
			if old.ImageURL != s.ImageURL {
				old.Tint = nil
			}
			old.Title, old.PodcastTitle, old.ImageURL, old.Description, old.PodcastGUID = s.Title, s.PodcastTitle, s.ImageURL, s.Description, s.PodcastGUID
			if s.DurationSeconds > 0 {
				old.DurationSeconds = s.DurationSeconds
			}
			old.UpdatedAt = now.UTC()
			f.shares[code] = old
			return old, false, nil
		}
	}
	if _, gone := f.takenDown[s.Code]; gone {
		return store.Share{}, false, store.ErrCodeTaken
	}
	if _, taken := f.shares[s.Code]; taken {
		return store.Share{}, false, store.ErrCodeTaken
	}
	if capped && f.createdSince(store.ShareDay(now)) >= f.dailyCap() {
		return store.Share{}, false, store.ErrShareCapReached
	}
	s.CreatedAt, s.UpdatedAt = now.UTC(), now.UTC()
	f.shares[s.Code] = s
	return s, true, nil
}

func (f *Fake) SetShareTint(_ context.Context, code, imageURL string, tint int) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return false, err
	}
	if tint < 0 || tint > 11 {
		return false, errors.New("fake: share tint out of range")
	}
	s, ok := f.shares[code]
	if !ok || s.ImageURL != imageURL || (s.Tint != nil && *s.Tint == tint) {
		return false, nil
	}
	s.Tint = &tint
	f.shares[code] = s
	return true, nil
}

func (f *Fake) TakeDownShare(_ context.Context, code string, now time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if _, ok := f.shares[code]; !ok {
		return store.ErrNotFound
	}
	delete(f.shares, code)
	if f.takenDown == nil {
		f.takenDown = map[string]time.Time{}
	}
	f.takenDown[code] = now.UTC()
	return nil
}

func (f *Fake) GetShare(_ context.Context, code string) (store.Share, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.Share{}, err
	}
	s, ok := f.shares[code]
	if !ok {
		if _, gone := f.takenDown[code]; gone {
			return store.Share{}, store.ErrShareGone
		}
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

func (f *Fake) ListSharesCreatedSince(_ context.Context, since time.Time, limit int) ([]store.Share, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return nil, err
	}
	var out []store.Share
	for _, s := range f.shares {
		if !s.CreatedAt.Before(since) {
			out = append(out, s)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].CreatedAt.Equal(out[j].CreatedAt) {
			return out[i].CreatedAt.After(out[j].CreatedAt)
		}
		return out[i].Code < out[j].Code
	})
	if limit < 0 {
		limit = 0
	}
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// createdSince counts the records created at or after since; f.mu is held.
func (f *Fake) createdSince(since time.Time) int {
	n := 0
	for _, s := range f.shares {
		if !s.CreatedAt.Before(since) {
			n++
		}
	}
	return n
}

// dailyCap is the stored cap or the default; f.mu is held.
func (f *Fake) dailyCap() int {
	if f.shareCap > 0 {
		return f.shareCap
	}
	return store.DefaultShareDailyCap
}

func (f *Fake) ShareDailyCap(context.Context) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	return f.dailyCap(), nil
}

func (f *Fake) SetShareDailyCap(_ context.Context, dailyCap int, _ time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if dailyCap < 1 || dailyCap > store.MaxShareDailyCap {
		return &store.ValidationError{Field: "dailyCap", Reason: fmt.Sprintf("must be between 1 and %d", store.MaxShareDailyCap)}
	}
	f.shareCap = dailyCap
	return nil
}

func (f *Fake) CountSharesCreatedSince(_ context.Context, since time.Time) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	return f.createdSince(since), nil
}

func (f *Fake) ClaimShareCapAlert(_ context.Context, day time.Time) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return false, err
	}
	day = store.ShareDay(day)
	if !f.shareAlertDay.IsZero() && !f.shareAlertDay.Before(day) {
		return false, nil
	}
	f.shareAlertDay = day
	return true, nil
}
