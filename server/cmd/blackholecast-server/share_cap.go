package main

import (
	"context"
	"errors"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/store"
)

// capAlertShares tells the alert about a creation the global daily cap
// refused (S5 of odd/tasks/launch-fixes.md). Only UpsertShareCapped is
// wrapped; the answer is the wrapped store's, unchanged.
type capAlertShares struct {
	store.ShareStore
	alert *errsummary.ShareCapAlert
	now   func() time.Time
}

func (c capAlertShares) UpsertShareCapped(ctx context.Context, s store.Share, now time.Time) (store.Share, bool, error) {
	out, created, err := c.ShareStore.UpsertShareCapped(ctx, s, now)
	if errors.Is(err, store.ErrShareCapReached) {
		c.alert.Notify(c.now()) // returns at once; the mail is sent in the background
	}
	return out, created, err
}

// withShareCapAlert returns ss, or ss wrapped so that the first refusal of a UTC
// day emails the address of the daily report through the report's mailer. With
// no report (rep nil: no address or no mail key) nothing can be sent and ss is
// returned as is. The day is claimed in the database before the send, so a
// restart or a second server does not repeat it.
func withShareCapAlert(ss store.ShareStore, rep *errsummary.Reporter, now func() time.Time) store.ShareStore {
	if rep == nil || rep.Mailer == nil {
		return ss
	}
	alert := &errsummary.ShareCapAlert{Mailer: rep.Mailer, To: rep.To, Name: rep.Name, Claim: ss.ClaimShareCapAlert, Cap: ss.ShareDailyCap}
	return capAlertShares{ShareStore: ss, alert: alert, now: now}
}
