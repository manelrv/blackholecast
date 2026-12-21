package storetest

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"testing"
	"time"

	"blackholecast/server/internal/store"
)

var t0 = time.Date(2026, 11, 20, 12, 0, 0, 0, time.UTC)

func hash(s string) []byte { h := sha256.Sum256([]byte(s)); return h[:] }

func tokens(name string, now time.Time) store.Tokens {
	return store.Tokens{AccessHash: hash("a-" + name), AccessExpires: now.Add(time.Hour),
		RefreshHash: hash("r-" + name), RefreshExpires: now.Add(90 * 24 * time.Hour)}
}

func matches(want string) func(salt, h []byte) bool {
	return func(salt, h []byte) bool { return bytes.Equal(h, hash(string(salt)+want)) }
}

func newCode(email, code string, now time.Time) store.NewLoginCode {
	salt := []byte("salt-" + email)
	return store.NewLoginCode{Email: email, Salt: salt, Hash: hash(string(salt) + code), Now: now, Expires: now.Add(10 * time.Minute)}
}

// reserveActive is what the handler does after the provider accepted the mail.
func reserveActive(ctx context.Context, s store.Store, c store.NewLoginCode, l store.RateLimit) (int64, error) {
	id, err := s.ReserveLoginCode(ctx, c, l)
	if err != nil {
		return 0, err
	}
	return id, s.ActivateLoginCode(ctx, id)
}

var lim = store.RateLimit{Max: 5, Window: time.Hour}

// Run executes the store contract against stores built by newStore (each
// subtest gets an empty one). Both the fake and Postgres must pass it.
func Run(t *testing.T, newStore func(t *testing.T) store.Store) {
	ctx := context.Background()
	sub := func(name string, fn func(t *testing.T, s store.Store)) {
		t.Run(name, func(t *testing.T) { fn(t, newStore(t)) })
	}
	signIn := func(s store.Store, email, code, device string, tk store.Tokens, now time.Time) (store.User, error) {
		return s.SignIn(ctx, store.SignInParams{Email: email, Check: matches(code), MaxAttempts: 5, DeviceName: device, Tokens: tk, Now: now})
	}
	open := func(t *testing.T, s store.Store, email, name string) (store.User, store.Tokens) {
		t.Helper()
		if _, err := reserveActive(ctx, s, newCode(email, "111111", t0), lim); err != nil {
			t.Fatal(err)
		}
		tk := tokens(name, t0)
		u, err := signIn(s, email, "111111", name, tk, t0)
		if err != nil {
			t.Fatal(err)
		}
		return u, tk
	}

	runSync(t, newStore)

	sub("sign in creates the user once", func(t *testing.T, s store.Store) {
		u1, _ := open(t, s, "a@example.com", "one")
		if u1.ID == "" || u1.Email != "a@example.com" {
			t.Fatalf("user = %+v", u1)
		}
		u2, _ := open(t, s, "a@example.com", "two")
		if !u1.Created || u2.Created {
			t.Errorf("Created: first sign in %v, second %v; want true, false", u1.Created, u2.Created)
		}
		if u2.ID != u1.ID {
			t.Errorf("second sign in created another user: %q vs %q", u2.ID, u1.ID)
		}
		got, err := s.GetUser(ctx, u1.ID)
		if err != nil || got.Email != "a@example.com" || !got.CreatedAt.Equal(t0) {
			t.Errorf("GetUser = %+v, %v", got, err)
		}
	})
	sub("wrong code counts attempts and five burn the code", func(t *testing.T, s store.Store) {
		if _, err := reserveActive(ctx, s, newCode("a@example.com", "111111", t0), lim); err != nil {
			t.Fatal(err)
		}
		for i := 1; i <= 4; i++ {
			if _, err := signIn(s, "a@example.com", "000000", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrInvalidCode) {
				t.Fatalf("attempt %d: %v, want ErrInvalidCode", i, err)
			}
		}
		if _, err := signIn(s, "a@example.com", "000000", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrTooManyAttempts) {
			t.Fatalf("attempt 5: %v, want ErrTooManyAttempts", err)
		}
		// Burned: even the right code no longer works.
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrTooManyAttempts) {
			t.Fatalf("right code after burn: %v, want ErrTooManyAttempts", err)
		}
		// A new code works again.
		if _, err := reserveActive(ctx, s, newCode("a@example.com", "222222", t0), lim); err != nil {
			t.Fatal(err)
		}
		if _, err := signIn(s, "a@example.com", "222222", "d", tokens("y", t0), t0); err != nil {
			t.Fatalf("new code: %v", err)
		}
	})
	sub("no code, expired code and reused code", func(t *testing.T, s store.Store) {
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrInvalidCode) {
			t.Errorf("no code: %v, want ErrInvalidCode", err)
		}
		if _, err := reserveActive(ctx, s, newCode("a@example.com", "111111", t0), lim); err != nil {
			t.Fatal(err)
		}
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0.Add(10*time.Minute)); !errors.Is(err, store.ErrCodeExpired) {
			t.Errorf("expired: %v, want ErrCodeExpired", err)
		}
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0.Add(9*time.Minute)); err != nil {
			t.Fatalf("just before expiry: %v", err)
		}
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("z", t0), t0.Add(9*time.Minute)); !errors.Is(err, store.ErrInvalidCode) {
			t.Errorf("reuse: %v, want ErrInvalidCode", err)
		}
	})
	sub("a new code voids earlier codes", func(t *testing.T, s store.Store) {
		reserveActive(ctx, s, newCode("a@example.com", "111111", t0), lim)
		reserveActive(ctx, s, newCode("a@example.com", "222222", t0.Add(time.Second)), lim)
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrInvalidCode) {
			t.Errorf("old code: %v, want ErrInvalidCode", err)
		}
		if _, err := signIn(s, "a@example.com", "222222", "d", tokens("x", t0), t0); err != nil {
			t.Errorf("new code: %v", err)
		}
	})
	sub("codes are per email", func(t *testing.T, s store.Store) {
		reserveActive(ctx, s, newCode("a@example.com", "111111", t0), lim)
		reserveActive(ctx, s, newCode("b@example.com", "222222", t0), lim)
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0); err != nil {
			t.Errorf("a: %v", err)
		}
	})
	sub("per-email rate limit counts voided codes and slides", func(t *testing.T, s store.Store) {
		var ids []int64
		for i := 0; i < 5; i++ {
			id, err := reserveActive(ctx, s, newCode("a@example.com", "111111", t0.Add(time.Duration(i)*time.Minute)), lim)
			if err != nil {
				t.Fatalf("code %d: %v", i, err)
			}
			ids = append(ids, id)
		}
		s.VoidLoginCode(ctx, ids[4])
		_, err := reserveActive(ctx, s, newCode("a@example.com", "111111", t0.Add(10*time.Minute)), lim)
		var rl *store.RateLimitedError
		if !errors.As(err, &rl) {
			t.Fatalf("sixth code: %v, want RateLimitedError", err)
		}
		if want := 50 * time.Minute; rl.RetryAfter != want {
			t.Errorf("RetryAfter = %s, want %s", rl.RetryAfter, want)
		}
		if _, err := reserveActive(ctx, s, newCode("b@example.com", "111111", t0.Add(10*time.Minute)), lim); err != nil {
			t.Errorf("other email limited: %v", err)
		}
		if _, err := reserveActive(ctx, s, newCode("a@example.com", "111111", t0.Add(61*time.Minute)), lim); err != nil {
			t.Errorf("after the window: %v", err)
		}
	})
	sub("a rate limited request leaves the active code usable", func(t *testing.T, s store.Store) {
		lim1 := store.RateLimit{Max: 1, Window: time.Hour}
		reserveActive(ctx, s, newCode("a@example.com", "111111", t0), lim1)
		if _, err := reserveActive(ctx, s, newCode("a@example.com", "222222", t0), lim1); err == nil {
			t.Fatal("want rate limit")
		}
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0); err != nil {
			t.Errorf("active code was voided by a rejected request: %v", err)
		}
	})
	sub("a reserved code is unusable until activated, and voids the active one", func(t *testing.T, s store.Store) {
		reserveActive(ctx, s, newCode("a@example.com", "111111", t0), lim)
		id, err := s.ReserveLoginCode(ctx, newCode("a@example.com", "222222", t0.Add(time.Second)), lim)
		if err != nil {
			t.Fatal(err)
		}
		for _, c := range []string{"111111", "222222"} { // neither is usable: fail closed
			if _, err := signIn(s, "a@example.com", c, "d", tokens("x", t0), t0); !errors.Is(err, store.ErrInvalidCode) {
				t.Errorf("code %s before activation: %v, want ErrInvalidCode", c, err)
			}
		}
		if err := s.ActivateLoginCode(ctx, id); err != nil {
			t.Fatal(err)
		}
		if _, err := signIn(s, "a@example.com", "222222", "d", tokens("x", t0), t0); err != nil {
			t.Errorf("activated code: %v", err)
		}
	})
	sub("activating a superseded reservation does nothing", func(t *testing.T, s store.Store) {
		first, _ := s.ReserveLoginCode(ctx, newCode("a@example.com", "111111", t0), lim)
		second, _ := s.ReserveLoginCode(ctx, newCode("a@example.com", "222222", t0.Add(time.Second)), lim)
		if err := s.ActivateLoginCode(ctx, first); err != nil {
			t.Fatal(err)
		}
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrInvalidCode) {
			t.Errorf("superseded code: %v, want ErrInvalidCode", err)
		}
		s.ActivateLoginCode(ctx, second)
		if _, err := signIn(s, "a@example.com", "222222", "d", tokens("x", t0), t0); err != nil {
			t.Errorf("newest code: %v", err)
		}
	})
	sub("never-activated reservations count toward the rate limit", func(t *testing.T, s store.Store) {
		lim2 := store.RateLimit{Max: 2, Window: time.Hour}
		s.ReserveLoginCode(ctx, newCode("a@example.com", "111111", t0), lim2)
		s.ReserveLoginCode(ctx, newCode("a@example.com", "222222", t0), lim2)
		if _, err := s.ReserveLoginCode(ctx, newCode("a@example.com", "333333", t0), lim2); err == nil {
			t.Error("third reservation was not limited")
		}
	})
	sub("purge deletes only codes created before the cutoff", func(t *testing.T, s store.Store) {
		reserveActive(ctx, s, newCode("old@example.com", "111111", t0), lim)
		reserveActive(ctx, s, newCode("new@example.com", "222222", t0.Add(2*time.Hour)), lim)
		n, err := s.PurgeLoginCodes(ctx, t0.Add(time.Hour))
		if err != nil || n != 1 {
			t.Fatalf("PurgeLoginCodes = %d, %v; want 1", n, err)
		}
		if _, err := signIn(s, "old@example.com", "111111", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrInvalidCode) {
			t.Errorf("purged code: %v", err)
		}
		if _, err := signIn(s, "new@example.com", "222222", "d", tokens("y", t0), t0.Add(2*time.Hour)); err != nil {
			t.Errorf("kept code: %v", err)
		}
	})
	sub("a voided code is unusable", func(t *testing.T, s store.Store) {
		id, _ := reserveActive(ctx, s, newCode("a@example.com", "111111", t0), lim)
		if err := s.VoidLoginCode(ctx, id); err != nil {
			t.Fatal(err)
		}
		if _, err := signIn(s, "a@example.com", "111111", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrInvalidCode) {
			t.Errorf("voided code: %v, want ErrInvalidCode", err)
		}
	})
	sub("authenticate: valid, unknown and expired", func(t *testing.T, s store.Store) {
		u, tk := open(t, s, "a@example.com", "one")
		sess, err := s.Authenticate(ctx, tk.AccessHash, t0.Add(59*time.Minute))
		if err != nil || sess.UserID != u.ID || sess.ID == "" {
			t.Fatalf("Authenticate = %+v, %v", sess, err)
		}
		if _, err := s.Authenticate(ctx, tk.AccessHash, t0.Add(time.Hour)); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("expired: %v", err)
		}
		if _, err := s.Authenticate(ctx, hash("nope"), t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("unknown: %v", err)
		}
	})
	sub("active users counts distinct users with a session used since", func(t *testing.T, s store.Store) {
		n := func(since time.Time) int {
			t.Helper()
			got, err := s.ActiveUsersSince(ctx, since)
			if err != nil {
				t.Fatalf("ActiveUsersSince: %v", err)
			}
			return got
		}
		if got := n(t0); got != 0 {
			t.Fatalf("empty store = %d", got)
		}
		_, a1 := open(t, s, "a@example.com", "one") // sign in is a use
		open(t, s, "a@example.com", "two")          // a second session of the same user
		_, b := open(t, s, "b@example.com", "three")
		if got := n(t0); got != 2 {
			t.Errorf("since the sign ins = %d, want 2 distinct users", got)
		}
		if got := n(t0.Add(time.Second)); got != 0 {
			t.Errorf("after the sign ins = %d, want 0", got)
		}
		if _, err := s.Authenticate(ctx, b.AccessHash, t0.Add(10*time.Minute)); err != nil {
			t.Fatal(err)
		}
		if got := n(t0.Add(time.Minute)); got != 1 {
			t.Errorf("one user authenticated later = %d, want 1", got)
		}
		next := tokens("rot", t0.Add(30*time.Minute))
		if _, err := s.Refresh(ctx, a1.RefreshHash, next, t0.Add(30*time.Minute)); err != nil {
			t.Fatal(err)
		}
		if got := n(t0.Add(20 * time.Minute)); got != 1 {
			t.Errorf("one user refreshed later = %d, want 1", got)
		}
		if got := n(t0.Add(time.Minute)); got != 2 {
			t.Errorf("both used since = %d, want 2", got)
		}
	})
	sub("refresh rotates both tokens", func(t *testing.T, s store.Store) {
		u, tk := open(t, s, "a@example.com", "one")
		next := tokens("two", t0.Add(30*time.Minute))
		got, err := s.Refresh(ctx, tk.RefreshHash, next, t0.Add(30*time.Minute))
		if err != nil || got.ID != u.ID {
			t.Fatalf("Refresh = %+v, %v", got, err)
		}
		if _, err := s.Authenticate(ctx, tk.AccessHash, t0.Add(31*time.Minute)); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("old access token still valid: %v", err)
		}
		if _, err := s.Authenticate(ctx, next.AccessHash, t0.Add(31*time.Minute)); err != nil {
			t.Errorf("new access token: %v", err)
		}
		if _, err := s.Refresh(ctx, next.RefreshHash, tokens("three", t0.Add(time.Hour)), t0.Add(time.Hour)); err != nil {
			t.Errorf("new refresh token: %v", err)
		}
	})
	sub("reusing a rotated refresh token revokes the session", func(t *testing.T, s store.Store) {
		_, tk := open(t, s, "a@example.com", "one")
		n1 := tokens("two", t0)
		n2 := tokens("three", t0)
		if _, err := s.Refresh(ctx, tk.RefreshHash, n1, t0); err != nil {
			t.Fatal(err)
		}
		if _, err := s.Refresh(ctx, n1.RefreshHash, n2, t0); err != nil {
			t.Fatal(err)
		}
		// The first token again (two rotations old): theft.
		if _, err := s.Refresh(ctx, tk.RefreshHash, tokens("evil", t0), t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Fatalf("reuse: %v, want ErrInvalidToken", err)
		}
		if _, err := s.Authenticate(ctx, n2.AccessHash, t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("access token survived revocation: %v", err)
		}
		if _, err := s.Refresh(ctx, n2.RefreshHash, tokens("late", t0), t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("current refresh token survived revocation: %v", err)
		}
	})
	sub("reuse revokes only that session", func(t *testing.T, s store.Store) {
		_, one := open(t, s, "a@example.com", "one")
		_, two := open(t, s, "a@example.com", "two")
		n1 := tokens("n", t0)
		s.Refresh(ctx, one.RefreshHash, n1, t0)
		s.Refresh(ctx, n1.RefreshHash, tokens("n2", t0), t0)
		s.Refresh(ctx, one.RefreshHash, tokens("evil", t0), t0) // two rotations old: theft
		if _, err := s.Authenticate(ctx, two.AccessHash, t0); err != nil {
			t.Errorf("other device logged out: %v", err)
		}
	})
	sub("replaying the last rotated token within the grace window is refused without revoking", func(t *testing.T, s store.Store) {
		_, tk := open(t, s, "a@example.com", "one")
		n1 := tokens("two", t0)
		if _, err := s.Refresh(ctx, tk.RefreshHash, n1, t0); err != nil {
			t.Fatal(err)
		}
		at := t0.Add(store.RefreshGrace - time.Second)
		if _, err := s.Refresh(ctx, tk.RefreshHash, tokens("lost-response", at), at); !errors.Is(err, store.ErrInvalidToken) {
			t.Fatalf("replay in the grace window: %v, want ErrInvalidToken", err)
		}
		if _, err := s.Authenticate(ctx, n1.AccessHash, at); err != nil {
			t.Errorf("the session was revoked by a retry: %v", err)
		}
		if _, err := s.Refresh(ctx, n1.RefreshHash, tokens("three", at), at); err != nil {
			t.Errorf("the current refresh token stopped working: %v", err)
		}
	})
	sub("replaying the last rotated token after the grace window revokes", func(t *testing.T, s store.Store) {
		_, tk := open(t, s, "a@example.com", "one")
		n1 := tokens("two", t0)
		s.Refresh(ctx, tk.RefreshHash, n1, t0)
		at := t0.Add(store.RefreshGrace + time.Second)
		if _, err := s.Refresh(ctx, tk.RefreshHash, tokens("late", at), at); !errors.Is(err, store.ErrInvalidToken) {
			t.Fatalf("late replay: %v", err)
		}
		if _, err := s.Authenticate(ctx, n1.AccessHash, at); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("the session survived a late replay: %v", err)
		}
	})
	sub("an older rotated token revokes even inside the grace window", func(t *testing.T, s store.Store) {
		_, tk := open(t, s, "a@example.com", "one")
		n1, n2 := tokens("two", t0), tokens("three", t0.Add(time.Second))
		s.Refresh(ctx, tk.RefreshHash, n1, t0)
		s.Refresh(ctx, n1.RefreshHash, n2, t0.Add(time.Second))
		at := t0.Add(2 * time.Second)
		if _, err := s.Refresh(ctx, tk.RefreshHash, tokens("evil", at), at); !errors.Is(err, store.ErrInvalidToken) {
			t.Fatalf("older reuse: %v", err)
		}
		if _, err := s.Authenticate(ctx, n2.AccessHash, at); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("the session survived an older reuse: %v", err)
		}
	})
	sub("the grace window protects only the latest rotation", func(t *testing.T, s store.Store) {
		_, tk := open(t, s, "a@example.com", "one")
		n1, n2 := tokens("two", t0), tokens("three", t0.Add(time.Hour))
		s.Refresh(ctx, tk.RefreshHash, n1, t0)
		s.Refresh(ctx, n1.RefreshHash, n2, t0.Add(time.Hour))
		// The first token's own rotation is long past the window.
		at := t0.Add(time.Hour + time.Second)
		if _, err := s.Refresh(ctx, tk.RefreshHash, tokens("evil", at), at); !errors.Is(err, store.ErrInvalidToken) {
			t.Fatalf("old reuse: %v", err)
		}
		if _, err := s.Refresh(ctx, n2.RefreshHash, tokens("x", at), at); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("the session survived: %v", err)
		}
	})
	sub("an expired used refresh token never revokes a live session", func(t *testing.T, s store.Store) {
		_, tk := open(t, s, "a@example.com", "one") // refresh expires t0+90d
		day := 24 * time.Hour
		s.Refresh(ctx, tk.RefreshHash, tokens("two", t0.Add(60*day)), t0.Add(60*day))
		n2 := tokens("three", t0.Add(80*day))
		if _, err := s.Refresh(ctx, tokens("two", t0.Add(60*day)).RefreshHash, n2, t0.Add(80*day)); err != nil {
			t.Fatal(err)
		}
		at := t0.Add(95 * day) // the first token is used and expired now
		if _, err := s.Refresh(ctx, tk.RefreshHash, tokens("evil", at), at); !errors.Is(err, store.ErrInvalidToken) {
			t.Fatalf("expired used token: %v, want ErrInvalidToken", err)
		}
		if _, err := s.Refresh(ctx, n2.RefreshHash, tokens("four", at), at); err != nil {
			t.Errorf("the live session was revoked by an expired token: %v", err)
		}
	})
	sub("rotation after an earlier token expired behaves the same everywhere", func(t *testing.T, s store.Store) {
		_, tk := open(t, s, "a@example.com", "one") // first token expires t0+90d
		day := 24 * time.Hour
		n1, n2, n3 := tokens("two", t0.Add(30*day)), tokens("three", t0.Add(60*day)), tokens("four", t0.Add(91*day))
		for _, step := range []struct {
			old []byte
			n   store.Tokens
			at  time.Time
		}{{tk.RefreshHash, n1, t0.Add(30 * day)}, {n1.RefreshHash, n2, t0.Add(60 * day)}, {n2.RefreshHash, n3, t0.Add(91 * day)}} {
			if _, err := s.Refresh(ctx, step.old, step.n, step.at); err != nil {
				t.Fatalf("rotation at %s: %v", step.at, err)
			}
		}
		at := t0.Add(92 * day)
		if _, err := s.Refresh(ctx, tk.RefreshHash, tokens("x", at), at); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("the expired first token: %v, want ErrInvalidToken", err)
		}
		if _, err := s.Refresh(ctx, n3.RefreshHash, tokens("y", at), at); err != nil {
			t.Errorf("the session after the expired token was replayed: %v", err)
		}
	})
	sub("refresh with unknown or expired token", func(t *testing.T, s store.Store) {
		_, tk := open(t, s, "a@example.com", "one")
		if _, err := s.Refresh(ctx, hash("nope"), tokens("n", t0), t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("unknown: %v", err)
		}
		if _, err := s.Refresh(ctx, tk.RefreshHash, tokens("n", t0), t0.Add(90*24*time.Hour)); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("expired: %v", err)
		}
	})
	sub("logout revokes only that session", func(t *testing.T, s store.Store) {
		_, one := open(t, s, "a@example.com", "one")
		_, two := open(t, s, "a@example.com", "two")
		sess, _ := s.Authenticate(ctx, one.AccessHash, t0)
		if err := s.Logout(ctx, sess.ID); err != nil {
			t.Fatal(err)
		}
		if _, err := s.Authenticate(ctx, one.AccessHash, t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("access after logout: %v", err)
		}
		if _, err := s.Refresh(ctx, one.RefreshHash, tokens("n", t0), t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("refresh after logout: %v", err)
		}
		if _, err := s.Authenticate(ctx, two.AccessHash, t0); err != nil {
			t.Errorf("other session: %v", err)
		}
	})
	sub("delete user removes everything of that user only", func(t *testing.T, s store.Store) {
		a, ta := open(t, s, "a@example.com", "one")
		_, tb := open(t, s, "b@example.com", "two")
		reserveActive(ctx, s, newCode("a@example.com", "333333", t0), lim) // pending code
		if err := s.DeleteUser(ctx, a.ID); err != nil {
			t.Fatal(err)
		}
		if _, err := s.GetUser(ctx, a.ID); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("user still there: %v", err)
		}
		if _, err := s.Authenticate(ctx, ta.AccessHash, t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("access token survived: %v", err)
		}
		if _, err := s.Refresh(ctx, ta.RefreshHash, tokens("n", t0), t0); !errors.Is(err, store.ErrInvalidToken) {
			t.Errorf("refresh token survived: %v", err)
		}
		if _, err := signIn(s, "a@example.com", "333333", "d", tokens("x", t0), t0); !errors.Is(err, store.ErrInvalidCode) {
			t.Errorf("pending code survived: %v", err)
		}
		if _, err := s.Authenticate(ctx, tb.AccessHash, t0); err != nil {
			t.Errorf("other user affected: %v", err)
		}
		if err := s.DeleteUser(ctx, a.ID); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("second delete: %v, want ErrNotFound", err)
		}
	})
	sub("get unknown user", func(t *testing.T, s store.Store) {
		if _, err := s.GetUser(ctx, "00000000-0000-0000-0000-000000000000"); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("err = %v, want ErrNotFound", err)
		}
	})
}
