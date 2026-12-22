package errsummary_test

import (
	"context"
	"errors"
	"log/slog"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/mailer"
)

// ---- creations refused by the global daily cap (S5 of odd/tasks/launch-fixes.md) ----

func TestShareRefusedIsCountedMergedAndReset(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	c.ShareRefused()
	c.ShareRefused()
	s := c.SnapshotAndReset()
	if s.SharesRefused != 2 {
		t.Errorf("SharesRefused = %d, want 2", s.SharesRefused)
	}
	if again := c.SnapshotAndReset(); again.SharesRefused != 0 {
		t.Errorf("not reset: %d", again.SharesRefused)
	}
	c.ShareRefused()
	c.Merge(s)
	if got := c.SnapshotAndReset().SharesRefused; got != 3 {
		t.Errorf("merged = %d, want 3", got)
	}
	var nilCounters *errsummary.Counters
	nilCounters.ShareRefused() // no-op, no panic
}

func TestFormatShowsHowManyCreationsTheDailyCapRefused(t *testing.T) {
	now := time.Date(2026, 12, 22, 7, 0, 0, 0, time.UTC)
	s := errsummary.Snapshot{Since: now.Add(-24 * time.Hour), Requests: 5, ShowShares: true, SharesCreated: 1000, SharesTotal: 1200, SharesRefused: 37}
	_, body := errsummary.Format(s, "v1", now, now.Add(-time.Hour))
	if want := "Share links created: 1000\nShare links stored: 1200\nShare links refused by the daily cap: 37\n"; !strings.Contains(body, want) {
		t.Errorf("body = %s", body)
	}
	s.SharesRefused = 0
	_, body = errsummary.Format(s, "v1", now, now.Add(-time.Hour))
	if !strings.Contains(body, "Share links refused by the daily cap: 0\n") {
		t.Errorf("zero refusals are shown like the other share lines: %s", body)
	}
	s.ShowShares = false
	_, body = errsummary.Format(s, "v1", now, now.Add(-time.Hour))
	if strings.Contains(body, "refused by the daily cap") {
		t.Errorf("line shown with shares off: %s", body)
	}
}

func TestSendNowReportsRefusedCreationsAndKeepsThemWhenTheSendFails(t *testing.T) {
	now := time.Date(2026, 12, 22, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	c.ShareRefused()
	c.ShareRefused()
	m := &fakeMailer{err: errors.New("down")}
	r := newReporter(c, m, fixedClock(now))
	r.ShareTotal = func(context.Context) (int, error) { return 9, nil }
	if err := r.SendNow(context.Background()); err == nil {
		t.Fatal("send error lost")
	}
	m.err = nil
	if err := r.SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	if got := m.sent[len(m.sent)-1].Text; !strings.Contains(got, "Share links refused by the daily cap: 2\n") {
		t.Errorf("retry lost the count: %s", got)
	}
}

// ---- the alert mail ----

type blockingMailer struct {
	fakeMailer
	sent    chan mailer.Message
	release chan struct{} // nil: send at once
}

func (m *blockingMailer) Send(ctx context.Context, msg mailer.Message) error {
	if m.release != nil {
		select {
		case <-m.release:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	m.sent <- msg
	return m.err
}

func newAlert(m mailer.Mailer, claim func(context.Context, time.Time) (bool, error)) *errsummary.ShareCapAlert {
	return &errsummary.ShareCapAlert{
		Mailer: m, To: "ops@example.org", Name: "prod", Claim: claim,
		Cap:    func(context.Context) (int, error) { return 1000, nil },
		Logger: slog.New(slog.NewTextHandler(&strings.Builder{}, nil)),
	}
}

func claimOnce() (func(context.Context, time.Time) (bool, error), *[]time.Time) {
	var mu sync.Mutex
	var days []time.Time
	var last time.Time
	return func(_ context.Context, day time.Time) (bool, error) {
		mu.Lock()
		defer mu.Unlock()
		days = append(days, day)
		if !last.IsZero() && !day.After(last) {
			return false, nil
		}
		last = day
		return true, nil
	}, &days
}

func waitMail(t *testing.T, m *blockingMailer) mailer.Message {
	t.Helper()
	select {
	case msg := <-m.sent:
		return msg
	case <-time.After(3 * time.Second):
		t.Fatal("no alert mail")
		return mailer.Message{}
	}
}

func noMail(t *testing.T, m *blockingMailer) {
	t.Helper()
	select {
	case msg := <-m.sent:
		t.Fatalf("unexpected mail: %+v", msg)
	case <-time.After(150 * time.Millisecond):
	}
}

func TestShareCapAlertSendsOneFixedMailPerUTCDay(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 10)}
	claim, days := claimOnce()
	a := newAlert(m, claim)
	day1 := time.Date(2026, 12, 22, 13, 5, 0, 0, time.UTC)
	a.Notify(day1)
	msg := waitMail(t, m)
	if msg.To != "ops@example.org" || msg.Subject != "BlackholeCast prod: share link cap reached 2026-12-22" {
		t.Errorf("to/subject = %q / %q", msg.To, msg.Subject)
	}
	wantText := "The global daily cap of new share links was reached on 2026-12-22 (UTC): 1000 per day.\n" +
		"New share links are refused until midnight UTC; raise the cap in the backoffice at /shares.\n"
	if msg.Text != wantText {
		t.Errorf("text = %q\nwant %q", msg.Text, wantText)
	}
	if msg.IdempotencyKey != "share-cap-2026-12-22" {
		t.Errorf("idempotency key = %q", msg.IdempotencyKey)
	}
	// More refusals the same day, in this process: no claim, no mail.
	for range 50 {
		a.Notify(day1.Add(time.Hour))
	}
	noMail(t, m)
	if len(*days) != 1 {
		t.Errorf("claims = %d, want 1 (a flood must not hit the database)", len(*days))
	}
	// The next UTC day alerts again.
	a.Notify(time.Date(2026, 12, 23, 0, 0, 1, 0, time.UTC))
	if msg := waitMail(t, m); msg.Subject != "BlackholeCast prod: share link cap reached 2026-12-23" {
		t.Errorf("next day subject = %q", msg.Subject)
	}
}

func TestShareCapAlertLosesTheClaimToAnotherProcess(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 1)}
	a := newAlert(m, func(context.Context, time.Time) (bool, error) { return false, nil })
	a.Notify(t0)
	noMail(t, m)
}

func TestShareCapAlertNeverSendsWhenTheClaimFails(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 1)}
	a := newAlert(m, func(context.Context, time.Time) (bool, error) { return false, errors.New("db down") })
	a.Notify(t0)
	noMail(t, m)
}

func TestShareCapAlertCarriesNoOtherData(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 1), fakeMailer: fakeMailer{err: errors.New("resend down")}}
	claim, _ := claimOnce()
	a := newAlert(m, claim)
	a.Notify(t0) // a failing mailer must not panic or block either
	msg := waitMail(t, m)
	for _, bad := range []string{"http", "@", "127.0.0.1"} {
		if strings.Contains(strings.ReplaceAll(msg.Text+msg.Subject, "ops@example.org", ""), bad) {
			t.Errorf("mail contains %q: %q", bad, msg.Text)
		}
	}
}

func TestShareCapAlertDoesNotBlockTheCaller(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 1), release: make(chan struct{})}
	claim, _ := claimOnce()
	a := newAlert(m, claim)
	a.Timeout = 200 * time.Millisecond
	done := make(chan struct{})
	go func() { a.Notify(t0); close(done) }()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("Notify waited for the mailer")
	}
	noMail(t, m) // the stuck send is abandoned at the timeout, nothing arrives
}

func TestShareCapAlertWithoutAMailerDoesNothing(t *testing.T) {
	var none *errsummary.ShareCapAlert
	none.Notify(t0) // nil alert: no-op
	called := false
	a := newAlert(nil, func(context.Context, time.Time) (bool, error) { called = true; return true, nil })
	a.Notify(t0)
	time.Sleep(100 * time.Millisecond)
	if called {
		t.Error("claimed the day with no mailer to send it")
	}
}
