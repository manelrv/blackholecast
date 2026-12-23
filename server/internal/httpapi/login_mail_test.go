package httpapi_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
)

// The global login email budget is a per-UTC-day counter of its own (S9 of
// odd/tasks/launch-fixes.md): account deletion, the 24 h purge and a late
// commit across midnight must not change what a day has counted.

func setStoreLoginMailCap(t *testing.T, st store.Store, limit int) {
	t.Helper()
	lm, ok := st.(store.LoginMailStore)
	if !ok {
		t.Fatal("the store has no login mail budget")
	}
	if err := lm.SetLoginMailDailyCap(context.Background(), limit, t0); err != nil {
		t.Fatal(err)
	}
}

// loginMailBackends runs fn against the fake and against Postgres.
func loginMailBackends(t *testing.T, fn func(*testing.T, *env, store.Store)) {
	t.Helper()
	t.Run("fake", func(t *testing.T) { e := newEnv(t); fn(t, e, e.st) })
	t.Run("postgres", func(t *testing.T) {
		p, err := store.Open(context.Background(), pgtest.SchemaURL(t))
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(p.Close)
		e := newEnv(t)
		e.h = httpapi.NewHandler(httpapi.WithStore(p), httpapi.WithMailer(e.mail), httpapi.WithClock(e.clock.now))
		fn(t, e, p)
	})
}

func TestLoginMailDeletionKeepsTheGlobalBudget(t *testing.T) {
	loginMailBackends(t, func(t *testing.T, e *env, st store.Store) {
		setStoreLoginMailCap(t, st, 1)
		user := e.signIn("first@example.org", "test")
		if gone := e.call("DELETE", "/v1/account", nil, bearer(user.AccessToken)); gone.Code != 204 {
			t.Fatalf("DELETE = %d %q", gone.Code, gone.Body.String())
		}
		rec := e.requestCode("second@example.org")
		e.wantError(rec, 429, "login_mail_limit")
		if rec.Header().Get("Retry-After") != "43200" || e.mail.count() != 1 {
			t.Fatalf("Retry-After=%q login mails=%d; want 43200 and 1", rec.Header().Get("Retry-After"), e.mail.count())
		}
	})
}

func TestLoginMailBudgetIsPerDayOfTheRequest(t *testing.T) {
	loginMailBackends(t, func(t *testing.T, _ *env, st store.Store) {
		setStoreLoginMailCap(t, st, 1)
		now := time.Date(2026, 12, 24, 0, 0, 0, 0, time.UTC)
		reserve := func(email string, at time.Time) error {
			_, err := st.ReserveLoginCode(context.Background(), store.NewLoginCode{Email: email, Salt: []byte("salt"), Hash: []byte("hash"), Now: at, Expires: at.Add(10 * time.Minute)}, store.RateLimit{Max: 5, Window: time.Hour})
			return err
		}
		if err := reserve("new-day@example.org", now); err != nil {
			t.Fatal(err)
		}
		if err := reserve("old-day@example.org", now.Add(-time.Millisecond)); err != nil {
			t.Fatalf("a request of the previous day, committed after the next day's: %v", err)
		}
		if err := reserve("old-day-2@example.org", now.Add(-time.Second)); !errors.Is(err, store.ErrLoginMailLimit) {
			t.Fatalf("the previous day is full: got %v, want ErrLoginMailLimit", err)
		}
	})
}

func TestLoginMailPurgeAndVoidOfAnOldDayKeepToday(t *testing.T) {
	loginMailBackends(t, func(t *testing.T, _ *env, st store.Store) {
		ctx := context.Background()
		setStoreLoginMailCap(t, st, 3)
		lm := st.(store.LoginMailStore)
		day := time.Date(2026, 12, 24, 0, 0, 0, 0, time.UTC)
		reserve := func(email string, at time.Time) int64 {
			t.Helper()
			id, err := st.ReserveLoginCode(ctx, store.NewLoginCode{Email: email, Salt: []byte("salt"), Hash: []byte("hash"), Now: at, Expires: at.Add(10 * time.Minute)}, store.RateLimit{Max: 5, Window: time.Hour})
			if err != nil {
				t.Fatal(err)
			}
			return id
		}
		reserve("purged@example.org", day.Add(-25*time.Hour))
		old := reserve("yesterday@example.org", day.Add(-time.Hour))
		current := reserve("today@example.org", day)
		counts := func(at time.Time, want int) {
			t.Helper()
			if got, err := lm.CountLoginMailSince(ctx, at); err != nil || got != want {
				t.Fatalf("count of %s = %d, err=%v; want %d", at.Format("2006-01-02"), got, err, want)
			}
		}
		counts(day, 1)
		if err := st.VoidLoginCode(ctx, old); err != nil {
			t.Fatal(err)
		}
		counts(day, 1)
		counts(day.Add(-24*time.Hour), 0)
		if err := st.VoidLoginCode(ctx, old); err != nil { // a second void gives nothing back
			t.Fatal(err)
		}
		counts(day.Add(-24*time.Hour), 0)
		if got, err := st.PurgeLoginCodes(ctx, day.Add(-12*time.Hour)); err != nil || got != 1 {
			t.Fatalf("purged=%d, err=%v; want 1", got, err)
		}
		counts(day.Add(-48*time.Hour), 1)
		counts(day, 1)
		if err := st.VoidLoginCode(ctx, current); err != nil {
			t.Fatal(err)
		}
		counts(day, 0)
	})
}
