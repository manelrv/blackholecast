package store

import (
	"context"
	"errors"
	"time"
)

// ErrLoginMailLimit is returned by ReserveLoginCode when the login code emails
// of the UTC day already number the global daily cap (S9 of
// odd/tasks/launch-fixes.md); nothing is reserved and nothing is voided. The
// per-address limits are checked first and answer *RateLimitedError.
var ErrLoginMailLimit = errors.New("store: daily login email cap reached")

// LoginMailLimitError is the error ReserveLoginCode returns for it: it carries
// the count and the cap the store refused with (read under the lock), so an
// alert reports them and not a later read. errors.Is(err, ErrLoginMailLimit)
// is true.
type LoginMailLimitError struct{ Used, Cap int }

func (e *LoginMailLimitError) Error() string        { return ErrLoginMailLimit.Error() }
func (e *LoginMailLimitError) Is(target error) bool { return target == ErrLoginMailLimit }

const (
	// DefaultLoginMailDailyCap is the cap while the backoffice has not set one:
	// 80, chosen when mail went through Resend's free plan (100 emails a day)
	// so the daily report and the alerts still fit; size it to the plan of the
	// provider in use in the backoffice (D58).
	DefaultLoginMailDailyCap = 80
	// MaxLoginMailDailyCap is the highest cap the backoffice can set.
	MaxLoginMailDailyCap = 100000
)

// The two alerts of the login email budget (S11): when 80 % of the cap is
// reached and when it is hit. Each is claimed once per UTC day.
const (
	LoginMailAlertWarn = "warn"
	LoginMailAlertCap  = "cap"
)

// LoginMailStore is the global login email budget (S9 of
// odd/tasks/launch-fixes.md): its cap, the count of the day and the claims of
// the alerts. The budget itself is enforced by ReserveLoginCode, in the same
// transaction as the reservation.
type LoginMailStore interface {
	// LoginMailDailyCap returns the cap: the stored one, or
	// DefaultLoginMailDailyCap when none was set.
	LoginMailDailyCap(ctx context.Context) (int, error)
	// SetLoginMailDailyCap stores the cap (1 to MaxLoginMailDailyCap) with
	// updated_at = now; *ValidationError, storing nothing, outside the range.
	// It applies to the next ReserveLoginCode, in every process.
	SetLoginMailDailyCap(ctx context.Context, dailyCap int, now time.Time) error
	// CountLoginMailSince returns the login code emails counted against the
	// budget on the UTC day that contains since: one for each reservation of
	// that day (the day of the request's own timestamp) that sends a mail,
	// less the ones voided after a failed send. It is a counter of its own:
	// deleting an account and purging old codes do not change it.
	CountLoginMailSince(ctx context.Context, since time.Time) (int, error)
	// ClaimLoginMailAlert records that the alert of kind (LoginMailAlertWarn or
	// LoginMailAlertCap) for the UTC day (a midnight) is being sent, and
	// reports whether the caller won: true for the first claim of that kind
	// and day, false for the same or an earlier day. Atomic across processes,
	// so each alert goes out once a day at most, restarts included. An unknown
	// kind is an error.
	ClaimLoginMailAlert(ctx context.Context, kind string, day time.Time) (bool, error)
}
