package storetest

import (
	"context"
	"time"

	"blackholecast/server/internal/store"
)

var _ store.MinBuildStore = (*Fake)(nil)

func (f *Fake) BuildLimits(_ context.Context) (map[string]store.BuildLimit, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return nil, err
	}
	out := make(map[string]store.BuildLimit, len(f.buildLimits))
	for k, v := range f.buildLimits {
		out[k] = v
	}
	return out, nil
}

func (f *Fake) SetMinBuild(_ context.Context, platform string, minBuild int, now time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if !store.ValidMinBuildPlatform(platform) {
		return &store.ValidationError{Field: "platform", Reason: "must be one of ios, android, macos, windows, linux"}
	}
	if minBuild < 0 || minBuild > store.MaxBuild {
		return &store.ValidationError{Field: "minBuild", Reason: "must be between 0 and 2147483647"}
	}
	l, ok := f.buildLimits[platform]
	if minBuild > l.HighestSeen {
		return &store.MinBuildAboveSeenError{HighestSeen: l.HighestSeen}
	}
	if !ok {
		return nil // nothing seen and nothing to remove
	}
	l.MinBuild, l.MinSetAt = minBuild, now.UTC()
	f.setLimit(platform, l)
	return nil
}

func (f *Fake) RaiseHighestBuild(_ context.Context, platform string, build int, _ time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if !store.ValidMinBuildPlatform(platform) {
		return &store.ValidationError{Field: "platform", Reason: "must be one of ios, android, macos, windows, linux"}
	}
	if build < 1 || build > store.MaxBuild {
		return &store.ValidationError{Field: "build", Reason: "must be between 1 and 2147483647"}
	}
	if l := f.buildLimits[platform]; build > l.HighestSeen {
		l.HighestSeen = build
		f.setLimit(platform, l)
	}
	return nil
}

func (f *Fake) setLimit(platform string, l store.BuildLimit) {
	if f.buildLimits == nil {
		f.buildLimits = map[string]store.BuildLimit{}
	}
	f.buildLimits[platform] = l
}
