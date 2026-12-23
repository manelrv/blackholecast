package main

import (
	"context"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/store"
)

// newLoginMailAlert is the alert of the login email budget (S11 of
// odd/tasks/launch-fixes.md): it emails the address of the daily report through
// the report's mailer when 80 % of the cap is reached and when it is hit, each
// at most once per UTC day, the day being claimed in the database before the
// send so a restart or a second server does not repeat it. With no report (rep
// nil, or no mailer: no address or no mail key) nothing can be sent and the
// answer is nil.
func newLoginMailAlert(lm store.LoginMailStore, rep *errsummary.Reporter) *errsummary.LoginMailAlert {
	if rep == nil || rep.Mailer == nil {
		return nil
	}
	return &errsummary.LoginMailAlert{
		Mailer: rep.Mailer, To: rep.To, Name: rep.Name,
		ClaimWarn: func(ctx context.Context, day time.Time) (bool, error) {
			return lm.ClaimLoginMailAlert(ctx, store.LoginMailAlertWarn, day)
		},
		ClaimCap: func(ctx context.Context, day time.Time) (bool, error) {
			return lm.ClaimLoginMailAlert(ctx, store.LoginMailAlertCap, day)
		},
		Cap: lm.LoginMailDailyCap, Count: lm.CountLoginMailSince,
	}
}
