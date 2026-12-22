package main

import (
	"context"
	"errors"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

type chanMailer struct{ sent chan mailer.Message }

func (m chanMailer) Send(_ context.Context, msg mailer.Message) error { m.sent <- msg; return nil }

func capShare(id string) store.Share {
	return store.Share{Code: "cap" + id + "xxxxx", Kind: "radio", StationID: "curated:" + id, Title: "Station " + id}
}

// The first creation the cap refuses sends the alert to the report address;
// later ones the same UTC day do not, and the refusal still reaches the caller.
func TestShareCapRefusalSendsOneAlertToTheReportAddress(t *testing.T) {
	now := time.Date(2026, 12, 22, 14, 0, 0, 0, time.UTC)
	fake := storetest.NewFake()
	if err := fake.SetShareDailyCap(context.Background(), 1, now); err != nil {
		t.Fatal(err)
	}
	m := chanMailer{sent: make(chan mailer.Message, 5)}
	rep := &errsummary.Reporter{Mailer: m, To: "ops@example.org", Name: "prod"}
	ss := withShareCapAlert(fake, rep)

	if _, created, err := ss.UpsertShareCapped(context.Background(), capShare("a"), now); err != nil || !created {
		t.Fatalf("under the cap: created=%v err=%v", created, err)
	}
	select {
	case msg := <-m.sent:
		t.Fatalf("mail before the cap was hit: %+v", msg)
	case <-time.After(100 * time.Millisecond):
	}
	for i := range 3 {
		if _, _, err := ss.UpsertShareCapped(context.Background(), capShare(string(rune('b'+i))), now); !errors.Is(err, store.ErrShareCapReached) {
			t.Fatalf("refusal %d: %v", i, err)
		}
	}
	select {
	case msg := <-m.sent:
		if msg.To != "ops@example.org" || msg.Subject != "BlackholeCast prod: share link cap reached 2026-12-22" {
			t.Errorf("mail = %+v", msg)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("no alert")
	}
	select {
	case msg := <-m.sent:
		t.Errorf("a second alert the same day: %+v", msg)
	case <-time.After(150 * time.Millisecond):
	}
	// Another process (same database, restarted server) does not repeat it.
	rep2 := &errsummary.Reporter{Mailer: m, To: "ops@example.org"}
	other := withShareCapAlert(fake, rep2)
	if _, _, err := other.UpsertShareCapped(context.Background(), capShare("z"), now); !errors.Is(err, store.ErrShareCapReached) {
		t.Fatal(err)
	}
	select {
	case msg := <-m.sent:
		t.Errorf("a restarted server repeated the alert: %+v", msg)
	case <-time.After(150 * time.Millisecond):
	}
}

// Without a configured mailer (no report) the store is returned as is.
func TestShareCapAlertIsOffWithoutTheReporter(t *testing.T) {
	fake := storetest.NewFake()
	if got := withShareCapAlert(fake, nil); got != store.ShareStore(fake) {
		t.Errorf("wrapped without a reporter: %T", got)
	}
}

// Everything but the capped upsert is the wrapped store's.
func TestShareCapAlertWrapperPassesTheStoreThrough(t *testing.T) {
	fake := storetest.NewFake()
	m := chanMailer{sent: make(chan mailer.Message, 1)}
	ss := withShareCapAlert(fake, &errsummary.Reporter{Mailer: m, To: "ops@example.org"})
	if _, _, err := ss.UpsertShare(context.Background(), capShare("a"), time.Now()); err != nil {
		t.Fatal(err)
	}
	if n, err := ss.CountShares(context.Background()); err != nil || n != 1 {
		t.Errorf("count = %d, %v", n, err)
	}
}

// The alert is claimed for the day of the instant the store refused at, even if
// the clock passes midnight meanwhile (the store call and the alert take the
// same instant): tomorrow's first alert stays unclaimed.
func TestShareCapAlertUsesTheInstantTheStoreRefusedAt(t *testing.T) {
	before := time.Date(2026, 12, 22, 23, 59, 59, 900_000_000, time.UTC)
	fake := storetest.NewFake()
	if err := fake.SetShareDailyCap(context.Background(), 1, before); err != nil {
		t.Fatal(err)
	}
	m := chanMailer{sent: make(chan mailer.Message, 5)}
	ss := withShareCapAlert(fake, &errsummary.Reporter{Mailer: m, To: "ops@example.org", Name: "prod"})
	if _, _, err := ss.UpsertShareCapped(context.Background(), capShare("a"), before); err != nil {
		t.Fatal(err)
	}
	if _, _, err := ss.UpsertShareCapped(context.Background(), capShare("b"), before); !errors.Is(err, store.ErrShareCapReached) {
		t.Fatal(err)
	}
	select {
	case msg := <-m.sent:
		if msg.Subject != "BlackholeCast prod: share link cap reached 2026-12-22" {
			t.Errorf("subject = %q, want the 22nd", msg.Subject)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("no alert")
	}
}
