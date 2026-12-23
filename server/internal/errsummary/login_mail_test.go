package errsummary_test

import (
	"context"
	"errors"
	"log/slog"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/mailer"
)

// ---- login code counters and report lines (S11 of odd/tasks/launch-fixes.md) ----

func TestLoginCodeCountersAreCountedMergedAndReset(t *testing.T) {
	c := errsummary.New(fixedClock(t0))
	c.LoginCodeSent()
	c.LoginCodeSent()
	c.LoginCodeRefusedByAddress()
	c.LoginCodeRefusedByCap()
	c.LoginCodeRefusedByCap()
	c.LoginCodeRefusedByCap()
	s := c.SnapshotAndReset()
	if s.LoginCodesSent != 2 || s.LoginCodesRefusedAddress != 1 || s.LoginCodesRefusedGlobal != 3 {
		t.Errorf("snapshot = %d, %d, %d; want 2, 1, 3", s.LoginCodesSent, s.LoginCodesRefusedAddress, s.LoginCodesRefusedGlobal)
	}
	if again := c.SnapshotAndReset(); again.LoginCodesSent+again.LoginCodesRefusedAddress+again.LoginCodesRefusedGlobal != 0 {
		t.Errorf("not reset: %+v", again)
	}
	c.LoginCodeSent()
	c.Merge(s)
	if got := c.SnapshotAndReset(); got.LoginCodesSent != 3 || got.LoginCodesRefusedAddress != 1 || got.LoginCodesRefusedGlobal != 3 {
		t.Errorf("merged = %+v", got)
	}
	var nilCounters *errsummary.Counters
	nilCounters.LoginCodeSent() // no-ops, no panic
	nilCounters.LoginCodeRefusedByAddress()
	nilCounters.LoginCodeRefusedByCap()
}

func TestFormatShowsTheLoginCodeLines(t *testing.T) {
	now := time.Date(2026, 12, 23, 7, 0, 0, 0, time.UTC)
	s := errsummary.Snapshot{Since: now.Add(-24 * time.Hour), Requests: 5, ShowLoginMail: true, LoginCodesSent: 41, LoginCodesRefusedAddress: 3, LoginCodesRefusedGlobal: 7}
	_, body := errsummary.Format(s, "v1", now, now.Add(-time.Hour))
	if want := "Login codes sent: 41\nLogin codes refused by the address limits: 3\nLogin codes refused by the daily cap: 7\n"; !strings.Contains(body, want) {
		t.Errorf("body = %s", body)
	}
	s.LoginCodesSent, s.LoginCodesRefusedAddress, s.LoginCodesRefusedGlobal = 0, 0, 0
	if _, body = errsummary.Format(s, "v1", now, now.Add(-time.Hour)); !strings.Contains(body, "Login codes sent: 0\n") {
		t.Errorf("zero counts are shown like the other lines: %s", body)
	}
	s.ShowLoginMail = false
	if _, body = errsummary.Format(s, "v1", now, now.Add(-time.Hour)); strings.Contains(body, "Login codes") {
		t.Errorf("lines shown with accounts off: %s", body)
	}
}

func TestSendNowReportsLoginCodesAndKeepsThemWhenTheSendFails(t *testing.T) {
	now := time.Date(2026, 12, 23, 7, 0, 0, 0, time.UTC)
	c := errsummary.New(fixedClock(now.Add(-24 * time.Hour)))
	c.LoginCodeSent()
	c.LoginCodeRefusedByCap()
	m := &fakeMailer{err: errors.New("down")}
	r := newReporter(c, m, fixedClock(now))
	r.LoginMail = true
	if err := r.SendNow(context.Background()); err == nil {
		t.Fatal("send error lost")
	}
	m.err = nil
	if err := r.SendNow(context.Background()); err != nil {
		t.Fatal(err)
	}
	got := m.sent[len(m.sent)-1].Text
	if !strings.Contains(got, "Login codes sent: 1\nLogin codes refused by the address limits: 0\nLogin codes refused by the daily cap: 1\n") {
		t.Errorf("retry lost the counts: %s", got)
	}
}

// ---- the alert mails ----

type loginAlertFixture struct {
	alert      *errsummary.LoginMailAlert
	m          *blockingMailer
	used, cap_ atomic.Int64
	claims     map[string]*[]time.Time
	mu         sync.Mutex
	taken      map[string]time.Time
}

func newLoginAlert(m *blockingMailer, capacity int) *loginAlertFixture {
	f := &loginAlertFixture{m: m, claims: map[string]*[]time.Time{"warn": {}, "cap": {}}, taken: map[string]time.Time{}}
	f.cap_.Store(int64(capacity))
	claim := func(kind string) func(context.Context, time.Time) (bool, error) {
		return func(_ context.Context, day time.Time) (bool, error) {
			f.mu.Lock()
			defer f.mu.Unlock()
			*f.claims[kind] = append(*f.claims[kind], day)
			if last, ok := f.taken[kind]; ok && !day.After(last) {
				return false, nil
			}
			f.taken[kind] = day
			return true, nil
		}
	}
	f.alert = &errsummary.LoginMailAlert{
		Mailer: m, To: "ops@example.org", Name: "prod",
		ClaimWarn: claim("warn"), ClaimCap: claim("cap"),
		Cap:    func(context.Context) (int, error) { return int(f.cap_.Load()), nil },
		Count:  func(context.Context, time.Time) (int, error) { return int(f.used.Load()), nil },
		Logger: slog.New(slog.NewTextHandler(&strings.Builder{}, nil)),
	}
	return f
}

func (f *loginAlertFixture) claimCount(kind string) int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(*f.claims[kind])
}

func TestLoginMailAlertWarnsAt80PercentAndAtTheCapOncePerUTCDay(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 10)}
	f := newLoginAlert(m, 80)
	day := time.Date(2026, 12, 23, 13, 5, 0, 0, time.UTC)

	f.used.Store(63) // 78.75 %: below
	f.alert.Sent(day)
	noMail(t, m)
	if f.claimCount("warn") != 0 {
		t.Error("claimed the warning below 80 %")
	}

	f.used.Store(64) // exactly 80 %
	f.alert.Sent(day)
	msg := waitMail(t, m)
	wantText := "Login code emails reached 80 % of the global daily cap on 2026-12-23 (UTC): 64 of 80.\n" +
		"At the cap, sign-in emails are refused until midnight UTC; raise the cap in the backoffice at /login-mail.\n"
	if msg.To != "ops@example.org" || msg.Subject != "BlackholeCast prod: login emails at 80 % of the daily cap 2026-12-23" || msg.Text != wantText || msg.IdempotencyKey != "login-mail-warn-2026-12-23" {
		t.Errorf("warning = %+v", msg)
	}
	f.used.Store(70)
	for range 30 { // more codes the same day below the cap: nothing more
		f.alert.Sent(day.Add(time.Hour))
	}
	noMail(t, m)
	if f.claimCount("warn") != 1 {
		t.Errorf("warning claims = %d, want 1 (a flood must not hit the database)", f.claimCount("warn"))
	}

	f.used.Store(80)
	f.alert.Sent(day.Add(2 * time.Hour))
	msg = waitMail(t, m)
	wantText = "The global daily cap of login code emails was reached on 2026-12-23 (UTC): 80 per day.\n" +
		"Sign-in emails are refused until midnight UTC; raise the cap in the backoffice at /login-mail.\n"
	if msg.Subject != "BlackholeCast prod: login email cap reached 2026-12-23" || msg.Text != wantText || msg.IdempotencyKey != "login-mail-cap-2026-12-23" {
		t.Errorf("cap alert = %+v", msg)
	}
	f.alert.Refused(day.Add(3*time.Hour), 80, 80) // refusals after it: nothing more
	f.alert.Sent(day.Add(3 * time.Hour))
	noMail(t, m)

	f.used.Store(64) // the next UTC day alerts again
	f.alert.Sent(time.Date(2026, 12, 24, 0, 0, 1, 0, time.UTC))
	if msg := waitMail(t, m); msg.Subject != "BlackholeCast prod: login emails at 80 % of the daily cap 2026-12-24" {
		t.Errorf("next day subject = %q", msg.Subject)
	}
}

func TestLoginMailAlertOnARefusalSendsBothAlertsEvenIfTheCountCannotBeRead(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 10)}
	f := newLoginAlert(m, 80)
	f.alert.Count = func(context.Context, time.Time) (int, error) { return 0, errors.New("count unavailable") }
	f.alert.Refused(t0, 80, 80)
	bothAlerts(t, m)
	f.alert.Refused(t0.Add(time.Minute), 80, 80)
	noMail(t, m)
	if f.claimCount("cap") != 1 || f.claimCount("warn") != 1 {
		t.Errorf("claims = cap %d, warn %d; want 1 each", f.claimCount("cap"), f.claimCount("warn"))
	}
}

func TestLoginMailAlertWithACapOfOneSendsBothAlerts(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 10)}
	f := newLoginAlert(m, 1)
	f.used.Store(1)
	f.alert.Sent(t0)
	a, b := waitMail(t, m), waitMail(t, m)
	if !(strings.Contains(a.Subject+b.Subject, "at 80 %") && strings.Contains(a.Subject+b.Subject, "cap reached")) {
		t.Errorf("subjects = %q, %q", a.Subject, b.Subject)
	}
}

func TestLoginMailAlertLosesTheClaimToAnotherProcess(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 1)}
	f := newLoginAlert(m, 80)
	lost := func(context.Context, time.Time) (bool, error) { return false, nil }
	f.alert.ClaimWarn, f.alert.ClaimCap = lost, lost
	f.used.Store(80)
	f.alert.Sent(t0)
	f.alert.Refused(t0, 80, 80)
	noMail(t, m)
}

func TestLoginMailAlertSendsNothingWhenTheDatabaseFailsAndTriesAgainLater(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 4)}
	f := newLoginAlert(m, 80)
	f.used.Store(70)
	failCount := atomic.Bool{}
	failCount.Store(true)
	f.alert.Count = func(context.Context, time.Time) (int, error) {
		if failCount.Load() {
			return 0, errors.New("db down")
		}
		return 70, nil
	}
	f.alert.Sent(t0)
	noMail(t, m)
	failClaim := atomic.Bool{}
	failClaim.Store(true)
	failCount.Store(false)
	f.alert.ClaimWarn = func(context.Context, time.Time) (bool, error) {
		if failClaim.Load() {
			return false, errors.New("db down")
		}
		return true, nil
	}
	f.alert.Sent(t0)
	noMail(t, m) // the claim failed: never send without it
	failClaim.Store(false)
	f.alert.Sent(t0) // the failures did not use up the day
	if msg := waitMail(t, m); !strings.Contains(msg.Subject, "at 80 %") {
		t.Errorf("subject = %q", msg.Subject)
	}
}

func TestLoginMailAlertCarriesNoAddressOrOtherData(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 4), fakeMailer: fakeMailer{err: errors.New("resend down")}}
	f := newLoginAlert(m, 80)
	f.used.Store(80)
	f.alert.Sent(t0) // a failing mailer must not panic or block either
	for range 2 {
		msg := waitMail(t, m)
		for _, bad := range []string{"http", "@", "127.0.0.1"} {
			if strings.Contains(strings.ReplaceAll(msg.Text+msg.Subject, "ops@example.org", ""), bad) {
				t.Errorf("mail contains %q: %q", bad, msg.Text)
			}
		}
	}
}

func TestLoginMailAlertDoesNotBlockTheCaller(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 1), release: make(chan struct{})}
	f := newLoginAlert(m, 80)
	f.alert.Timeout = 200 * time.Millisecond
	f.used.Store(80)
	done := make(chan struct{})
	go func() { f.alert.Sent(t0); f.alert.Refused(t0, 80, 80); close(done) }()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("the alert waited for the mailer")
	}
	noMail(t, m)
}

func TestLoginMailAlertWithoutAMailerDoesNothing(t *testing.T) {
	var none *errsummary.LoginMailAlert
	none.Sent(t0) // nil alert: no-op
	none.Refused(t0, 80, 80)
	f := newLoginAlert(&blockingMailer{}, 80)
	f.alert.Mailer = nil // a typed nil pointer would not be a nil interface
	var called atomic.Bool
	f.alert.ClaimWarn = func(context.Context, time.Time) (bool, error) { called.Store(true); return true, nil }
	f.alert.ClaimCap = f.alert.ClaimWarn
	f.used.Store(80)
	f.alert.Sent(t0)
	f.alert.Refused(t0, 80, 80)
	time.Sleep(100 * time.Millisecond)
	if called.Load() {
		t.Error("claimed the day with no mailer to send it")
	}
}

func bothAlerts(t *testing.T, m *blockingMailer) {
	t.Helper()
	first := waitMail(t, m)
	select {
	case second := <-m.sent:
		joined := first.Subject + second.Subject
		if !strings.Contains(joined, "80 %") || !strings.Contains(joined, "cap reached") {
			t.Fatalf("alerts: %q, %q", first.Subject, second.Subject)
		}
	case <-time.After(500 * time.Millisecond):
		t.Fatalf("got %q only; want both the warning and the cap alert", first.Subject)
	}
}

func TestARefusalAfterTheCapIsLoweredSendsBothAlerts(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 2)}
	f := newLoginAlert(m, 10)
	f.used.Store(4)
	f.alert.Sent(t0)
	noMail(t, m)
	f.cap_.Store(4)
	f.alert.Refused(t0.Add(time.Minute), 4, 4)
	bothAlerts(t, m)
}

func TestARefusalRetriesAWarningClaimThatFailed(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 2)}
	f := newLoginAlert(m, 5)
	f.used.Store(5)
	original := f.alert.ClaimWarn
	failed := make(chan struct{})
	f.alert.ClaimWarn = func(ctx context.Context, day time.Time) (bool, error) {
		select {
		case <-failed:
			return original(ctx, day)
		default:
			close(failed)
			return false, errors.New("claim unavailable")
		}
	}
	f.alert.Sent(t0)
	if first := waitMail(t, m); !strings.Contains(first.Subject, "cap reached") {
		t.Fatalf("first alert: %q, want the cap alert", first.Subject)
	}
	f.alert.Refused(t0.Add(time.Minute), 5, 5)
	if got := waitMail(t, m); !strings.Contains(got.Subject, "80 %") {
		t.Fatalf("retry alert: %q, want the 80 %% warning", got.Subject)
	}
}

// The alerts report the count and the cap the store refused with, not a later
// read: a refusal at 4 of 4 followed by a raise of the cap to 10 must not
// email "10 of 10".
func TestLoginMailRefusalDoesNotInventUsageAfterCapRaise(t *testing.T) {
	m := &blockingMailer{sent: make(chan mailer.Message, 2)}
	f := newLoginAlert(m, 10) // the cap was raised after the refusal
	f.used.Store(4)
	f.alert.Refused(t0, 4, 4)
	warn, capped := waitMail(t, m), waitMail(t, m)
	if warn.Subject > capped.Subject {
		warn, capped = capped, warn
	}
	if !strings.Contains(capped.Text, "4 of 4") && !strings.Contains(warn.Text, "4 of 4") {
		t.Fatalf("figures of the refusal lost: %q / %q", warn.Text, capped.Text)
	}
	if strings.Contains(warn.Text+capped.Text, "10") {
		t.Fatalf("refusal at 4/4 followed by a raise to 10 emailed false figures: %q / %q", warn.Text, capped.Text)
	}
}
