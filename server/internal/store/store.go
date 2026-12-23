// Package store defines the accounts storage contract and its Postgres
// implementation. Every method takes the current time explicitly so callers
// (and tests) control the clock.
package store

import (
	"context"
	"errors"
	"fmt"
	"time"
)

// User is an account.
type User struct {
	ID        string
	Email     string // normalized: trimmed, lower-cased
	CreatedAt time.Time
	// Created is true only in the result of the SignIn that created the user.
	Created bool
}

// Session is an authenticated device session.
type Session struct {
	ID     string
	UserID string
}

// Tokens are the SHA-256 hashes (never the tokens) of a freshly issued pair.
type Tokens struct {
	AccessHash     []byte
	AccessExpires  time.Time
	RefreshHash    []byte
	RefreshExpires time.Time
}

// NewLoginCode is a code to store; Hash is SHA-256(Salt || code).
type NewLoginCode struct {
	Email   string
	Salt    []byte
	Hash    []byte
	Now     time.Time
	Expires time.Time
	// DayMax is the most codes one address may have created within the last
	// LoginCodeRetention (24 hours, a sliding window) on top of the RateLimit
	// passed to ReserveLoginCode (S10 of odd/tasks/launch-fixes.md); 0 means no
	// daily limit. The window is the retention because the rows it counts are
	// kept exactly that long.
	DayMax int
	// NoMail is set for a code that sends no email (the review account): it
	// does not count against the global login email budget and is not refused
	// by it.
	NoMail bool
}

// RateLimit allows at most Max items per sliding Window.
type RateLimit struct {
	Max    int
	Window time.Duration
}

// SignInParams describes a code exchange. Check receives the stored salt and
// hash of the active code and reports whether the submitted code matches.
type SignInParams struct {
	Email       string
	Check       func(salt, hash []byte) bool
	MaxAttempts int
	DeviceName  string
	Tokens      Tokens
	Now         time.Time
}

// LoginCodeRetention is how long login code rows are kept after creation. It
// must exceed the per-email rate limit window, which counts those rows.
const LoginCodeRetention = 24 * time.Hour

// RefreshGrace is how long after a rotation a replay of the token that was
// rotated in that last rotation is only refused (a lost response or a parallel
// refresh) instead of revoking the session.
const RefreshGrace = 30 * time.Second

// Errors returned by Store methods; compare with errors.Is.
var (
	ErrInvalidCode     = errors.New("store: invalid code")
	ErrCodeExpired     = errors.New("store: code expired")
	ErrTooManyAttempts = errors.New("store: too many attempts")
	ErrInvalidToken    = errors.New("store: invalid token")
	ErrNotFound        = errors.New("store: not found")
)

// RateLimitedError is returned by CreateLoginCode when the per-email budget is
// spent; RetryAfter is the time until a slot frees up.
type RateLimitedError struct{ RetryAfter time.Duration }

func (e *RateLimitedError) Error() string {
	return fmt.Sprintf("store: rate limited, retry in %s", e.RetryAfter)
}

// Store persists accounts, login codes and sessions.
type Store interface {
	// ReserveLoginCode stores a new code as INACTIVE: it cannot be used until
	// ActivateLoginCode. In one transaction it voids every earlier code for the
	// email (active or not) and counts toward lim, failing with
	// *RateLimitedError when the email already has lim.Max codes created within
	// lim.Window (voided, burned and never-activated codes count), or c.DayMax
	// within the last 24 hours. Then, unless c.NoMail, the global login email
	// budget (S9, LoginMailStore): when the codes that send a mail since the UTC
	// midnight before c.Now already number the cap, ErrLoginMailLimit. The
	// count and the insert are atomic across concurrent callers and servers, so
	// the cap is never exceeded. A refusal reserves and voids nothing.
	ReserveLoginCode(ctx context.Context, c NewLoginCode, lim RateLimit) (id int64, err error)
	// ActivateLoginCode makes a reserved code usable, once the mail provider
	// accepted it. It does nothing if the code was voided or superseded by a
	// newer reservation. A reservation that is never activated (failed or
	// uncertain send) stays unusable without any further write.
	ActivateLoginCode(ctx context.Context, id int64) error
	// VoidLoginCode makes a code unusable (best-effort cleanup after a failed
	// send; safety does not depend on it) and gives its slot in the global
	// login email budget back: it is only called for a mail that was not sent.
	VoidLoginCode(ctx context.Context, id int64) error
	// PurgeLoginCodes deletes every code created before olderThan and returns
	// how many it deleted.
	PurgeLoginCodes(ctx context.Context, olderThan time.Time) (int64, error)
	// SignIn checks the active code for the email, and on success consumes it,
	// creates the user if needed and opens a session. Errors: ErrInvalidCode
	// (no active code, or wrong code; a wrong code counts an attempt),
	// ErrCodeExpired, ErrTooManyAttempts (the code has been burned).
	SignIn(ctx context.Context, p SignInParams) (User, error)
	// Refresh rotates a session's tokens. A refresh token that was already
	// rotated revokes the whole session. Unknown, expired or reused tokens:
	// ErrInvalidToken.
	Refresh(ctx context.Context, oldRefreshHash []byte, next Tokens, now time.Time) (User, error)
	// Authenticate resolves an access token hash; ErrInvalidToken when unknown,
	// expired or revoked.
	Authenticate(ctx context.Context, accessHash []byte, now time.Time) (Session, error)
	// ActiveUsersSince counts the distinct users with a session used at or
	// after since (sign in, refresh, or an authenticated request: the last use
	// is coarse, see Authenticate). Sessions that were revoked are gone.
	ActiveUsersSince(ctx context.Context, since time.Time) (int, error)
	// Logout revokes a session.
	Logout(ctx context.Context, sessionID string) error
	// GetUser returns an account; ErrNotFound when it does not exist.
	GetUser(ctx context.Context, id string) (User, error)
	// DeleteUser deletes the user, sessions and login codes for the user's
	// email in one transaction.
	DeleteUser(ctx context.Context, id string) error
	// Sync applies the request's items and returns the page of changes after
	// its cursor, in one transaction (see SyncParams and SyncResult). Each
	// item is stored only if its (updated_at, device_id) is greater than the
	// stored one (updated_at clamped to the server clock plus SyncClockSkew
	// first); every stored change gets the next per-user sequence number.
	// Errors: ErrNotFound (no such user, also when deleted meanwhile),
	// ErrInvalidCursor (cursor beyond the user's last sequence number; nothing
	// is applied).
	Sync(ctx context.Context, p SyncParams) (SyncResult, error)
}

// Pinger is implemented by stores backed by a database server (Postgres), so
// /health can tell whether it answers; the in-memory fake cannot.
type Pinger interface {
	// Ping checks that the database answers.
	Ping(ctx context.Context) error
}

// DatabaseSizer is implemented by stores that can tell how big their database
// is (Postgres); the in-memory fake cannot.
type DatabaseSizer interface {
	// DatabaseSize is the size of the database in bytes.
	DatabaseSize(ctx context.Context) (int64, error)
}
