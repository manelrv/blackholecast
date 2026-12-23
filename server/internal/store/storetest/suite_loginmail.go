package storetest

import (
	"context"
	"errors"
	"testing"
	"time"

	"blackholecast/server/internal/store"
)

// LoginMailFixture is a store with the login code reservation and the login
// email budget (S9 and S10 of odd/tasks/launch-fixes.md).
type LoginMailFixture interface {
	store.Store
	store.LoginMailStore
}

// RunLoginMail executes the per-address daily cap and the global login email
// budget contract against stores built by newStore (each subtest gets an empty
// one). Both the fake and Postgres must pass it.
func RunLoginMail(t *testing.T, newStore func(t *testing.T) LoginMailFixture) {
	ctx := context.Background()
	sub := func(name string, fn func(t *testing.T, s LoginMailFixture)) {
		t.Run("loginmail/"+name, func(t *testing.T) { fn(t, newStore(t)) })
	}
	hourly := store.RateLimit{Max: 100, Window: time.Hour} // out of the way of the daily cap
	reserve := func(s LoginMailFixture, email string, now time.Time, mut func(*store.NewLoginCode)) (int64, error) {
		c := newCode(email, "111111", now)
		if mut != nil {
			mut(&c)
		}
		return s.ReserveLoginCode(ctx, c, hourly)
	}
	count := func(t *testing.T, s LoginMailFixture, since time.Time) int {
		t.Helper()
		n, err := s.CountLoginMailSince(ctx, since)
		if err != nil {
			t.Fatal(err)
		}
		return n
	}
	day := store.ShareDay(t0)

	sub("the per-address daily cap slides over 24 hours", func(t *testing.T, s LoginMailFixture) {
		withDay := func(c *store.NewLoginCode) { c.DayMax = 3 }
		for i := 0; i < 3; i++ { // spread over hours, so the hourly window never matters
			if _, err := reserve(s, "a@example.com", t0.Add(time.Duration(2*i)*time.Hour), withDay); err != nil {
				t.Fatalf("code %d: %v", i, err)
			}
		}
		_, err := reserve(s, "a@example.com", t0.Add(6*time.Hour), withDay)
		var rl *store.RateLimitedError
		if !errors.As(err, &rl) {
			t.Fatalf("fourth code in a day: %v, want RateLimitedError", err)
		}
		if want := 18 * time.Hour; rl.RetryAfter != want {
			t.Errorf("RetryAfter = %s, want %s (the oldest code leaves the 24 h window)", rl.RetryAfter, want)
		}
		if _, err := reserve(s, "b@example.com", t0.Add(6*time.Hour), withDay); err != nil {
			t.Errorf("another address limited: %v", err)
		}
		if _, err := reserve(s, "a@example.com", t0.Add(24*time.Hour+time.Second), withDay); err != nil {
			t.Errorf("after the oldest left the window: %v", err)
		}
	})
	sub("the daily cap counts voided and never-activated codes and spares the active one when it refuses", func(t *testing.T, s LoginMailFixture) {
		withDay := func(c *store.NewLoginCode) { c.DayMax = 2 }
		first, err := reserve(s, "a@example.com", t0, withDay)
		if err != nil {
			t.Fatal(err)
		}
		if err := s.ActivateLoginCode(ctx, first); err != nil {
			t.Fatal(err)
		}
		if _, err := reserve(s, "a@example.com", t0.Add(2*time.Hour), withDay); err != nil { // never activated, voids the first
			t.Fatal(err)
		}
		if _, err := reserve(s, "a@example.com", t0.Add(4*time.Hour), withDay); err == nil {
			t.Error("a third code in a day was not limited")
		}
	})
	sub("no daily cap without DayMax", func(t *testing.T, s LoginMailFixture) {
		for i := 0; i < 12; i++ {
			if _, err := reserve(s, "a@example.com", t0.Add(time.Duration(i)*time.Second), nil); err != nil {
				t.Fatalf("code %d: %v", i, err)
			}
		}
	})

	sub("the global cap defaults to 80 and is stored", func(t *testing.T, s LoginMailFixture) {
		if n, err := s.LoginMailDailyCap(ctx); err != nil || n != 80 {
			t.Fatalf("default cap = %d, %v; want 80", n, err)
		}
		if err := s.SetLoginMailDailyCap(ctx, 12, t0); err != nil {
			t.Fatal(err)
		}
		if n, err := s.LoginMailDailyCap(ctx); err != nil || n != 12 {
			t.Fatalf("cap = %d, %v; want 12", n, err)
		}
		if err := s.SetLoginMailDailyCap(ctx, store.MaxLoginMailDailyCap, t0); err != nil {
			t.Errorf("the upper bound: %v", err)
		}
		for _, bad := range []int{0, -1, store.MaxLoginMailDailyCap + 1} {
			if err := s.SetLoginMailDailyCap(ctx, bad, t0); err == nil {
				t.Errorf("cap %d accepted", bad)
			}
		}
		if n, _ := s.LoginMailDailyCap(ctx); n != store.MaxLoginMailDailyCap {
			t.Errorf("a refused value changed the cap to %d", n)
		}
	})
	sub("over the global cap nothing is reserved and the next UTC day starts again", func(t *testing.T, s LoginMailFixture) {
		if err := s.SetLoginMailDailyCap(ctx, 2, t0); err != nil {
			t.Fatal(err)
		}
		// The first address has an active code that a refused request must not void.
		keep, err := reserve(s, "a@example.com", t0, nil)
		if err != nil {
			t.Fatal(err)
		}
		if err := s.ActivateLoginCode(ctx, keep); err != nil {
			t.Fatal(err)
		}
		if _, err := reserve(s, "b@example.com", t0.Add(time.Minute), nil); err != nil {
			t.Fatal(err)
		}
		_, err = reserve(s, "a@example.com", t0.Add(2*time.Minute), nil)
		if !errors.Is(err, store.ErrLoginMailLimit) {
			t.Fatalf("third code of the day: %v, want ErrLoginMailLimit", err)
		}
		if n := count(t, s, day); n != 2 {
			t.Errorf("count after a refusal = %d, want 2", n)
		}
		if _, err := s.SignIn(ctx, store.SignInParams{Email: "a@example.com", Check: matches("111111"), MaxAttempts: 5, DeviceName: "d", Tokens: tokens("k", t0), Now: t0.Add(3 * time.Minute)}); err != nil {
			t.Errorf("the active code was voided by a refused request: %v", err)
		}
		// 23:59:59 is still the same day; the instant of midnight starts the next.
		if _, err := reserve(s, "c@example.com", day.Add(24*time.Hour-time.Second), nil); !errors.Is(err, store.ErrLoginMailLimit) {
			t.Errorf("last second of the day: %v, want ErrLoginMailLimit", err)
		}
		if _, err := reserve(s, "c@example.com", day.Add(24*time.Hour), nil); err != nil {
			t.Errorf("at UTC midnight: %v", err)
		}
		if n := count(t, s, day.Add(24*time.Hour)); n != 1 {
			t.Errorf("count of the new day = %d, want 1", n)
		}
	})
	sub("a raised cap applies to the next reservation", func(t *testing.T, s LoginMailFixture) {
		if err := s.SetLoginMailDailyCap(ctx, 1, t0); err != nil {
			t.Fatal(err)
		}
		reserve(s, "a@example.com", t0, nil)
		if _, err := reserve(s, "b@example.com", t0, nil); !errors.Is(err, store.ErrLoginMailLimit) {
			t.Fatalf("over the cap: %v", err)
		}
		if err := s.SetLoginMailDailyCap(ctx, 2, t0); err != nil {
			t.Fatal(err)
		}
		if _, err := reserve(s, "b@example.com", t0, nil); err != nil {
			t.Errorf("after raising the cap: %v", err)
		}
	})
	sub("every reservation counts, superseded ones too", func(t *testing.T, s LoginMailFixture) {
		for i := 0; i < 3; i++ {
			reserve(s, "a@example.com", t0.Add(time.Duration(i)*time.Second), nil)
		}
		if n := count(t, s, day); n != 3 {
			t.Errorf("count = %d, want 3 (each reservation sends a mail)", n)
		}
	})
	sub("a code that sends no mail neither counts nor is limited", func(t *testing.T, s LoginMailFixture) {
		if err := s.SetLoginMailDailyCap(ctx, 1, t0); err != nil {
			t.Fatal(err)
		}
		noMail := func(c *store.NewLoginCode) { c.NoMail = true }
		if _, err := reserve(s, "review@example.com", t0, noMail); err != nil {
			t.Fatal(err)
		}
		if _, err := reserve(s, "a@example.com", t0, nil); err != nil {
			t.Fatalf("the review code used the budget: %v", err)
		}
		if _, err := reserve(s, "review@example.com", t0.Add(time.Second), noMail); err != nil {
			t.Errorf("a no-mail code was limited by the exhausted cap: %v", err)
		}
		if n := count(t, s, day); n != 1 {
			t.Errorf("count = %d, want 1", n)
		}
	})
	sub("voiding a code after a failed send gives its slot back", func(t *testing.T, s LoginMailFixture) {
		if err := s.SetLoginMailDailyCap(ctx, 1, t0); err != nil {
			t.Fatal(err)
		}
		id, err := reserve(s, "a@example.com", t0, nil)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := reserve(s, "b@example.com", t0, nil); !errors.Is(err, store.ErrLoginMailLimit) {
			t.Fatalf("second code: %v", err)
		}
		if err := s.VoidLoginCode(ctx, id); err != nil {
			t.Fatal(err)
		}
		if n := count(t, s, day); n != 0 {
			t.Errorf("count after the void = %d, want 0", n)
		}
		if _, err := reserve(s, "b@example.com", t0, nil); err != nil {
			t.Errorf("after the slot was released: %v", err)
		}
	})
	sub("the per-address limits answer before the global cap", func(t *testing.T, s LoginMailFixture) {
		if err := s.SetLoginMailDailyCap(ctx, 1, t0); err != nil {
			t.Fatal(err)
		}
		one := store.RateLimit{Max: 1, Window: time.Hour}
		if _, err := s.ReserveLoginCode(ctx, newCode("a@example.com", "111111", t0), one); err != nil {
			t.Fatal(err)
		}
		_, err := s.ReserveLoginCode(ctx, newCode("a@example.com", "222222", t0), one)
		var rl *store.RateLimitedError
		if !errors.As(err, &rl) {
			t.Errorf("address at its limit with the cap spent: %v, want RateLimitedError", err)
		}
	})

	sub("each alert of a UTC day is claimed once", func(t *testing.T, s LoginMailFixture) {
		claim := func(kind string, d time.Time) bool {
			t.Helper()
			ok, err := s.ClaimLoginMailAlert(ctx, kind, d)
			if err != nil {
				t.Fatal(err)
			}
			return ok
		}
		if !claim(store.LoginMailAlertWarn, day) {
			t.Fatal("the first claim failed")
		}
		if claim(store.LoginMailAlertWarn, day) {
			t.Error("the warning of one day was claimed twice")
		}
		if !claim(store.LoginMailAlertCap, day) {
			t.Error("the cap alert shares the warning's claim")
		}
		if claim(store.LoginMailAlertCap, day) {
			t.Error("the cap alert of one day was claimed twice")
		}
		if claim(store.LoginMailAlertWarn, day.Add(-24*time.Hour)) {
			t.Error("an earlier day was claimed after a later one")
		}
		if !claim(store.LoginMailAlertWarn, day.Add(24*time.Hour)) {
			t.Error("the next day could not be claimed")
		}
		if _, err := s.ClaimLoginMailAlert(ctx, "other", day); err == nil {
			t.Error("an unknown alert kind was accepted")
		}
		if err := s.SetLoginMailDailyCap(ctx, 7, t0); err != nil {
			t.Fatal(err)
		}
		if !claim(store.LoginMailAlertCap, day.Add(24*time.Hour)) {
			t.Error("setting the cap lost the claim state of the cap alert")
		}
		if claim(store.LoginMailAlertWarn, day.Add(24*time.Hour)) {
			t.Error("setting the cap reset the claim of the warning")
		}
		if n, _ := s.LoginMailDailyCap(ctx); n != 7 {
			t.Errorf("claiming changed the cap: %d", n)
		}
	})
}
