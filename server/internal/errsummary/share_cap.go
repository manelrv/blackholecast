package errsummary

import (
	"context"
	"fmt"
	"log/slog"
	"sync"
	"time"

	"blackholecast/server/internal/mailer"
)

// defaultAlertTimeout bounds the claim, the cap read and the mail send of one
// alert.
const defaultAlertTimeout = 10 * time.Second

// ShareCapAlert emails the maintainer once per UTC day when the global daily
// cap on new share links is first hit (S5 of odd/tasks/launch-fixes.md). The
// mail has fixed text: the cap, the day and what to do; no share content and
// no client address.
//
// Notify never blocks and never fails the request that called it: the work
// runs in a goroutine with a timeout. At most one mail goes out per UTC day:
// this process remembers the day it already handled, so a flood of refusals
// costs nothing, and Claim records the day in the database before the send, so
// a restart or a second server cannot send it again. A claimed day whose send
// fails is not retried (the daily report still counts the refusals).
type ShareCapAlert struct {
	Mailer mailer.Mailer // nil: nothing is sent
	To     string
	Name   string // the server name, in the subject; empty leaves it out
	// Claim records the UTC day (a midnight) and reports whether this caller
	// won it (store.ShareStore.ClaimShareCapAlert). Cap reads the current cap
	// for the text.
	Claim   func(ctx context.Context, day time.Time) (bool, error)
	Cap     func(ctx context.Context) (int, error)
	Timeout time.Duration // default 10 s
	Logger  *slog.Logger  // default slog.Default()

	mu      sync.Mutex
	handled time.Time // the UTC day this process already took care of
}

// Notify says that a creation was refused at now. It does nothing on a nil
// alert or without a mailer.
func (a *ShareCapAlert) Notify(now time.Time) {
	if a == nil || a.Mailer == nil || a.Claim == nil || a.Cap == nil {
		return
	}
	now = now.UTC()
	day := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
	a.mu.Lock()
	if a.handled.Equal(day) {
		a.mu.Unlock()
		return
	}
	a.handled = day
	a.mu.Unlock()
	go a.send(day)
}

func (a *ShareCapAlert) send(day time.Time) {
	logger := a.Logger
	if logger == nil {
		logger = slog.Default()
	}
	timeout := a.Timeout
	if timeout <= 0 {
		timeout = defaultAlertTimeout
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	retryLater := func() { // nothing was claimed: the next refusal tries again
		a.mu.Lock()
		if a.handled.Equal(day) {
			a.handled = time.Time{}
		}
		a.mu.Unlock()
	}
	limit, err := a.Cap(ctx)
	if err != nil {
		logger.Warn("share cap alert not sent: the cap could not be read")
		retryLater()
		return
	}
	won, err := a.Claim(ctx, day)
	if err != nil {
		logger.Warn("share cap alert not sent: the day could not be claimed")
		retryLater()
		return
	}
	if !won {
		return // another process sent it, or it was sent before a restart
	}
	date := day.Format("2006-01-02")
	subject := "BlackholeCast: share link cap reached " + date
	if a.Name != "" {
		subject = "BlackholeCast " + a.Name + ": share link cap reached " + date
	}
	text := fmt.Sprintf("The global daily cap of new share links was reached on %s (UTC): %d per day.\n"+
		"New share links are refused until midnight UTC; raise the cap in the backoffice at /shares.\n", date, limit)
	if err := a.Mailer.Send(ctx, mailer.Message{To: a.To, Subject: subject, Text: text, IdempotencyKey: "share-cap-" + date}); err != nil {
		logger.Warn("share cap alert send failed")
	}
}
