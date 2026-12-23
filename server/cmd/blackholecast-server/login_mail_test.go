package main

import (
	"context"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

func waitLoginMail(t *testing.T, m chanMailer) mailer.Message {
	t.Helper()
	select {
	case msg := <-m.sent:
		return msg
	case <-time.After(3 * time.Second):
		t.Fatal("no alert mail")
		return mailer.Message{}
	}
}

func noLoginMail(t *testing.T, m chanMailer) {
	t.Helper()
	select {
	case msg := <-m.sent:
		t.Fatalf("unexpected mail: %+v", msg)
	case <-time.After(150 * time.Millisecond):
	}
}

// The alert reads the cap and the count of the database the server runs on and
// claims each alert there, so a restarted server does not repeat it (S11 of
// odd/tasks/launch-fixes.md).
func TestLoginMailAlertWiringWarnsAt80PercentThenAtTheCapAndSurvivesARestart(t *testing.T) {
	ctx := context.Background()
	now := time.Date(2026, 12, 23, 14, 0, 0, 0, time.UTC)
	fake := storetest.NewFake()
	if err := fake.SetLoginMailDailyCap(ctx, 5, now); err != nil {
		t.Fatal(err)
	}
	m := chanMailer{sent: make(chan mailer.Message, 8)}
	rep := &errsummary.Reporter{Mailer: m, To: "ops@example.org", Name: "prod"}
	alert := newLoginMailAlert(fake, rep)
	reserve := func(email string) {
		t.Helper()
		c := store.NewLoginCode{Email: email, Salt: []byte("s"), Hash: []byte("h"), Now: now, Expires: now.Add(time.Minute)}
		if _, err := fake.ReserveLoginCode(ctx, c, store.RateLimit{Max: 10, Window: time.Hour}); err != nil {
			t.Fatal(err)
		}
		alert.Sent(now)
	}
	for _, e := range []string{"a", "b", "c"} {
		reserve(e + "@example.com")
	}
	noLoginMail(t, m) // 3 of 5 is 60 %
	reserve("d@example.com")
	if msg := waitLoginMail(t, m); msg.Subject != "BlackholeCast prod: login emails at 80 % of the daily cap 2026-12-23" || msg.To != "ops@example.org" {
		t.Errorf("warning = %+v", msg)
	}
	reserve("e@example.com")
	if msg := waitLoginMail(t, m); msg.Subject != "BlackholeCast prod: login email cap reached 2026-12-23" {
		t.Errorf("cap alert = %+v", msg)
	}
	// A restarted server (new alert, same database) repeats neither.
	again := newLoginMailAlert(fake, rep)
	again.Sent(now)
	again.Refused(now, 5, 5)
	noLoginMail(t, m)
}

func TestLoginMailAlertIsOffWithoutTheReporter(t *testing.T) {
	if got := newLoginMailAlert(storetest.NewFake(), nil); got != nil {
		t.Errorf("alert without a reporter: %+v", got)
	}
	if got := newLoginMailAlert(storetest.NewFake(), &errsummary.Reporter{}); got != nil {
		t.Errorf("alert without a mailer: %+v", got)
	}
}

// The daily report gets the login code lines when the store is there.
func TestConnectReportAddsTheLoginCodeLines(t *testing.T) {
	rep := &errsummary.Reporter{}
	connectReport(rep, storetest.NewFake(), "")
	if !rep.LoginMail {
		t.Error("the report does not show the login code lines")
	}
}
