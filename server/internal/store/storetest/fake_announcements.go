package storetest

import (
	"context"
	"time"

	"blackholecast/server/internal/store"
)

var _ store.AnnouncementStore = (*Fake)(nil)

// clone copies the slices and pointers of a, so the caller and the fake never
// share them; nil lists become empty ones, as Postgres returns them.
func cloneAnnouncement(a store.Announcement) store.Announcement {
	a.Platforms = append([]string{}, a.Platforms...)
	a.Languages = append([]string{}, a.Languages...)
	if a.Link != nil {
		l := *a.Link
		a.Link = &l
	}
	if a.MinBuild != nil {
		v := *a.MinBuild
		a.MinBuild = &v
	}
	if a.MaxBuild != nil {
		v := *a.MaxBuild
		a.MaxBuild = &v
	}
	if a.Texts.ES != nil {
		v := *a.Texts.ES
		a.Texts.ES = &v
	}
	if a.Texts.CA != nil {
		v := *a.Texts.CA
		a.Texts.CA = &v
	}
	a.StartsAt, a.EndsAt = a.StartsAt.UTC(), a.EndsAt.UTC()
	return a
}

func (f *Fake) ListCurrentAnnouncements(_ context.Context, now time.Time, q store.AnnouncementQuery) ([]store.Announcement, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return nil, err
	}
	out := []store.Announcement{}
	for _, a := range f.announcements {
		if a.Current(now, q) {
			out = append(out, cloneAnnouncement(a))
		}
	}
	store.SortCurrent(out)
	return out, nil
}

func (f *Fake) ListAnnouncements(_ context.Context) ([]store.Announcement, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return nil, err
	}
	out := []store.Announcement{}
	for _, a := range f.announcements {
		out = append(out, cloneAnnouncement(a))
	}
	store.SortAll(out)
	return out, nil
}

func (f *Fake) GetAnnouncement(_ context.Context, id string) (store.Announcement, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.Announcement{}, err
	}
	a, ok := f.announcements[id]
	if !ok {
		return store.Announcement{}, store.ErrNotFound
	}
	return cloneAnnouncement(a), nil
}

func (f *Fake) CreateAnnouncement(_ context.Context, a store.Announcement, now time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if err := a.Validate(); err != nil {
		return err
	}
	if _, ok := f.announcements[a.ID]; ok {
		return store.ErrAlreadyExists
	}
	a = cloneAnnouncement(a)
	a.CreatedAt, a.UpdatedAt = now.UTC(), now.UTC()
	if f.announcements == nil {
		f.announcements = map[string]store.Announcement{}
	}
	f.announcements[a.ID] = a
	return nil
}

func (f *Fake) UpdateAnnouncement(_ context.Context, a store.Announcement, now time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if err := a.Validate(); err != nil {
		return err
	}
	old, ok := f.announcements[a.ID]
	if !ok {
		return store.ErrNotFound
	}
	a = cloneAnnouncement(a)
	a.CreatedAt, a.UpdatedAt = old.CreatedAt, now.UTC()
	f.announcements[a.ID] = a
	return nil
}

func (f *Fake) DeleteAnnouncement(_ context.Context, id string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if _, ok := f.announcements[id]; !ok {
		return store.ErrNotFound
	}
	delete(f.announcements, id)
	return nil
}
