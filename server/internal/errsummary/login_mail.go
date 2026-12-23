package errsummary

import (
	"context"
	"fmt"
	"log/slog"
	"sync"
	"time"

	"blackholecast/server/internal/mailer"
)

// LoginMailAlert emails the maintainer about the global daily budget of login
// code emails (S9 and S11 of odd/tasks/launch-fixes.md): once per UTC day when
// 80 % of the cap is reached and once per UTC day when it is hit. The mails
// have fixed text: the day, the numbers and what to do; never an address of
// anyone who asked for a code.
//
// Sent and Refused never block and never fail the request that called them:
// the work runs in a goroutine with a timeout. Each alert goes out at most once
// per UTC day: this process remembers the days it already handled, so a flood
// of requests costs nothing once an alert is done, and the claim records the day
// in the database before the send, so a restart or a second server cannot send
// it again. A claimed day whose send fails is not retried (the daily report
// still has the counts); a read or a claim that fails is retried by the next
// send or refusal. Every send and every refusal looks at the count, so at 80 %
// or more the warning is tried whenever it was not claimed that day, and at the
// cap both alerts go (each once a day).
type LoginMailAlert struct {
	Mailer mailer.Mailer // nil: nothing is sent
	To     string
	Name   string // the server name, in the subject; empty leaves it out
	// ClaimWarn and ClaimCap record the UTC day (a midnight) of that alert and
	// report whether this caller won it (store.LoginMailStore.ClaimLoginMailAlert
	// for the kinds LoginMailAlertWarn and LoginMailAlertCap).
	ClaimWarn, ClaimCap func(ctx context.Context, day time.Time) (bool, error)
	// Cap reads the current cap and Count the emails counted against it on the
	// UTC day of the given time (a midnight).
	Cap     func(ctx context.Context) (int, error)
	Count   func(ctx context.Context, since time.Time) (int, error)
	Timeout time.Duration // default 10 s
	Logger  *slog.Logger  // default slog.Default()

	mu              sync.Mutex
	warnDay, capDay time.Time // the UTC days this process already took care of
}

func (a *LoginMailAlert) ready() bool {
	return a != nil && a.Mailer != nil && a.ClaimWarn != nil && a.ClaimCap != nil && a.Cap != nil && a.Count != nil
}

func utcDay(t time.Time) time.Time {
	t = t.UTC()
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
}

// Sent says that a login code email was accepted at now: it reads the count and
// sends the alerts the count calls for.
func (a *LoginMailAlert) Sent(now time.Time) {
	if !a.ready() {
		return
	}
	day := utcDay(now)
	a.mu.Lock()
	done := a.warnDay.Equal(day) && a.capDay.Equal(day)
	a.mu.Unlock()
	if done {
		return
	}
	go a.check(day)
}

// Refused says that the global cap refused a request at now, when the store
// counted used emails against a cap of limit (the figures it refused with, not
// a later read: the cap may have been raised since). The cap is hit, and the
// warning is owed too if it was not claimed.
func (a *LoginMailAlert) Refused(now time.Time, used, limit int) {
	if !a.ready() {
		return
	}
	day := utcDay(now)
	a.mu.Lock()
	done := a.warnDay.Equal(day) && a.capDay.Equal(day)
	a.mu.Unlock()
	if done {
		return
	}
	go func() {
		ctx, cancel, logger := a.context()
		defer cancel()
		a.evaluate(ctx, logger, day, used, limit)
	}()
}

func (a *LoginMailAlert) context() (context.Context, context.CancelFunc, *slog.Logger) {
	logger := a.Logger
	if logger == nil {
		logger = slog.Default()
	}
	timeout := a.Timeout
	if timeout <= 0 {
		timeout = defaultAlertTimeout
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	return ctx, cancel, logger
}

// check reads the cap and the count and sends the alerts they call for.
func (a *LoginMailAlert) check(day time.Time) {
	ctx, cancel, logger := a.context()
	defer cancel()
	limit, err := a.Cap(ctx)
	if err != nil {
		logger.Warn("login mail alert not checked: the cap could not be read")
		return
	}
	used, err := a.Count(ctx, day)
	if err != nil {
		logger.Warn("login mail alert not checked: the count could not be read")
		return
	}
	a.evaluate(ctx, logger, day, used, limit)
}

// evaluate sends the alerts that used emails against a cap of limit call for.
func (a *LoginMailAlert) evaluate(ctx context.Context, logger *slog.Logger, day time.Time, used, limit int) {
	if used*5 >= limit*4 { // 80 % or more
		a.alert(ctx, logger, day, &a.warnDay, a.ClaimWarn, "warn",
			"BlackholeCast%s: login emails at 80 %% of the daily cap %s",
			fmt.Sprintf("Login code emails reached 80 %% of the global daily cap on %s (UTC): %d of %d.\n"+
				"At the cap, sign-in emails are refused until midnight UTC; raise the cap in the backoffice at /login-mail.\n", day.Format("2006-01-02"), used, limit))
	}
	if used >= limit {
		a.alert(ctx, logger, day, &a.capDay, a.ClaimCap, "cap",
			"BlackholeCast%s: login email cap reached %s", capText(day, limit))
	}
}

func capText(day time.Time, limit int) string {
	return fmt.Sprintf("The global daily cap of login code emails was reached on %s (UTC): %d per day.\n"+
		"Sign-in emails are refused until midnight UTC; raise the cap in the backoffice at /login-mail.\n", day.Format("2006-01-02"), limit)
}

// alert claims the day for one alert and sends its mail. handled is the day
// this process remembers for that alert; it is set once the claim was decided
// (won or lost), not when the claim failed.
func (a *LoginMailAlert) alert(ctx context.Context, logger *slog.Logger, day time.Time, handled *time.Time,
	claim func(context.Context, time.Time) (bool, error), kind, subjectFormat, text string) {
	a.mu.Lock()
	if handled.Equal(day) {
		a.mu.Unlock()
		return
	}
	a.mu.Unlock()
	won, err := claim(ctx, day)
	if err != nil {
		logger.Warn("login mail alert not sent: the day could not be claimed")
		return
	}
	a.mu.Lock()
	*handled = day
	a.mu.Unlock()
	if !won {
		return // another process sent it, or it was sent before a restart
	}
	name := ""
	if a.Name != "" {
		name = " " + a.Name
	}
	date := day.Format("2006-01-02")
	subject := fmt.Sprintf(subjectFormat, name, date)
	if err := a.Mailer.Send(ctx, mailer.Message{To: a.To, Subject: subject, Text: text, IdempotencyKey: "login-mail-" + kind + "-" + date}); err != nil {
		logger.Warn("login mail alert send failed")
	}
}
