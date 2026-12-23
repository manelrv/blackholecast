package storetest

import (
	"context"
	"fmt"
	"time"

	"blackholecast/server/internal/store"
)

// loginMailCap is the cap in force; f.mu is held.
func (f *Fake) loginMailCap() int {
	if f.mailCap == 0 {
		return store.DefaultLoginMailDailyCap
	}
	return f.mailCap
}

// countMail counts the codes that send a mail and were created at or after
// since; f.mu is held.
func (f *Fake) countMail(since time.Time) int {
	n := 0
	for _, c := range f.codes {
		if !c.noMail && !c.released && !c.created.Before(since) {
			n++
		}
	}
	return n
}

func (f *Fake) LoginMailDailyCap(context.Context) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	return f.loginMailCap(), nil
}

func (f *Fake) SetLoginMailDailyCap(_ context.Context, dailyCap int, _ time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	if dailyCap < 1 || dailyCap > store.MaxLoginMailDailyCap {
		return &store.ValidationError{Field: "dailyCap", Reason: fmt.Sprintf("must be between 1 and %d", store.MaxLoginMailDailyCap)}
	}
	f.mailCap = dailyCap
	return nil
}

func (f *Fake) CountLoginMailSince(_ context.Context, since time.Time) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	return f.countMail(since), nil
}

func (f *Fake) ClaimLoginMailAlert(_ context.Context, kind string, day time.Time) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return false, err
	}
	if kind != store.LoginMailAlertWarn && kind != store.LoginMailAlertCap {
		return false, fmt.Errorf("store: unknown login mail alert %q", kind)
	}
	day = store.ShareDay(day)
	if last, ok := f.mailAlerts[kind]; ok && !last.Before(day) {
		return false, nil
	}
	if f.mailAlerts == nil {
		f.mailAlerts = map[string]time.Time{}
	}
	f.mailAlerts[kind] = day
	return true, nil
}
