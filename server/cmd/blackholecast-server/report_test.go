package main

import (
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
	"context"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
)

func TestServerReportFromEnv(t *testing.T) {
	const key, addr = "re_fake_test_value", "ops@example.org"
	base := func(extra map[string]string) func(string) string {
		env := map[string]string{"RESEND_API_KEY": key}
		for k, v := range extra {
			env[k] = v
		}
		return func(k string) string { return env[k] }
	}
	now := func() time.Time { return time.Date(2026, 12, 6, 10, 0, 0, 0, time.UTC) }

	for name, tc := range map[string]struct {
		env      map[string]string
		wantTo   string
		wantHour int
	}{
		"default hour":  {map[string]string{"BLACKHOLECAST_REPORT_EMAIL": addr}, addr, 7},
		"explicit hour": {map[string]string{"BLACKHOLECAST_REPORT_EMAIL": addr, "BLACKHOLECAST_REPORT_HOUR_UTC": "0"}, addr, 0},
		"last hour":     {map[string]string{"BLACKHOLECAST_REPORT_EMAIL": addr, "BLACKHOLECAST_REPORT_HOUR_UTC": "23"}, addr, 23},
		"trimmed":       {map[string]string{"BLACKHOLECAST_REPORT_EMAIL": " " + addr + "\n", "BLACKHOLECAST_REPORT_HOUR_UTC": " 9 "}, addr, 9},
	} {
		t.Run(name, func(t *testing.T) {
			logs := captureLogs(t)
			_, gotKey, gotFrom := stubMailer(t)
			stats := errsummary.New(now)
			r := newReporter(base(tc.env), stats, now)
			if r == nil {
				t.Fatalf("reporter disabled: %s", logs)
			}
			if r.To != tc.wantTo || r.Hour != tc.wantHour || r.Counters != stats || r.Version != version || r.Mailer == nil {
				t.Errorf("reporter = %+v", r)
			}
			if *gotKey != key || *gotFrom != defaultMailFrom {
				t.Errorf("mailer built with key %q from %q", *gotKey, *gotFrom)
			}
			if strings.Contains(logs.String(), addr) || strings.Contains(logs.String(), key) {
				t.Errorf("logs contain a value: %s", logs)
			}
		})
	}

	t.Run("uses MAIL_FROM", func(t *testing.T) {
		captureLogs(t)
		_, _, gotFrom := stubMailer(t)
		if newReporter(base(map[string]string{"BLACKHOLECAST_REPORT_EMAIL": addr, "MAIL_FROM": " Me <me@example.org>\n"}), errsummary.New(now), now) == nil {
			t.Fatal("disabled")
		}
		if *gotFrom != "Me <me@example.org>" {
			t.Errorf("from = %q", *gotFrom)
		}
	})

	t.Run("unset is silently off", func(t *testing.T) {
		logs := captureLogs(t)
		stubMailer(t)
		if newReporter(base(nil), errsummary.New(now), now) != nil {
			t.Error("enabled without an address")
		}
		if strings.Contains(logs.String(), "WARN") {
			t.Errorf("warned: %s", logs)
		}
	})

	for name, env := range map[string]map[string]string{
		"blank address":       {"BLACKHOLECAST_REPORT_EMAIL": " \n"},
		"not an address":      {"BLACKHOLECAST_REPORT_EMAIL": "not-an-address"},
		"display name":        {"BLACKHOLECAST_REPORT_EMAIL": "Ops <ops@example.org>"},
		"two addresses":       {"BLACKHOLECAST_REPORT_EMAIL": "a@example.org,b@example.org"},
		"hour too big":        {"BLACKHOLECAST_REPORT_EMAIL": addr, "BLACKHOLECAST_REPORT_HOUR_UTC": "24"},
		"negative hour":       {"BLACKHOLECAST_REPORT_EMAIL": addr, "BLACKHOLECAST_REPORT_HOUR_UTC": "-1"},
		"hour not a number":   {"BLACKHOLECAST_REPORT_EMAIL": addr, "BLACKHOLECAST_REPORT_HOUR_UTC": "seven"},
		"blank hour":          {"BLACKHOLECAST_REPORT_EMAIL": addr, "BLACKHOLECAST_REPORT_HOUR_UTC": " "},
		"mail not configured": {"BLACKHOLECAST_REPORT_EMAIL": addr, "RESEND_API_KEY": " "},
	} {
		t.Run("disabled: "+name, func(t *testing.T) {
			logs := captureLogs(t)
			stubMailer(t)
			if newReporter(base(env), errsummary.New(now), now) != nil {
				t.Fatal("reporter enabled")
			}
			if !strings.Contains(logs.String(), "server report disabled") {
				t.Errorf("no start-up warning: %q", logs)
			}
			for _, v := range env {
				// Values under 3 characters ("24", "-1") match log timestamps.
				if v = strings.TrimSpace(v); len(v) >= 3 && strings.Contains(logs.String(), v) {
					t.Errorf("logs contain the value %q: %s", v, logs)
				}
			}
		})
	}
}

func TestServerReportName(t *testing.T) {
	now := func() time.Time { return time.Date(2026, 12, 6, 10, 0, 0, 0, time.UTC) }
	for name, tc := range map[string]struct{ env, want string }{
		"default":         {"", "unnamed"},
		"blank":           {" \n", "unnamed"},
		"set":             {"api.blackholecast.com", "api.blackholecast.com"},
		"trimmed":         {"  api-dev \n", "api-dev"},
		"control chars":   {"api\r\nBcc: x@example.org\x00", "apiBcc: x@example.org"},
		"only controls":   {"\r\n\t", "unnamed"},
		"cut to 40 runes": {strings.Repeat("é", 60), strings.Repeat("é", 40)},
	} {
		t.Run(name, func(t *testing.T) {
			captureLogs(t)
			stubMailer(t)
			env := map[string]string{"RESEND_API_KEY": "re_fake_test_value", "BLACKHOLECAST_REPORT_EMAIL": "ops@example.org", "BLACKHOLECAST_SERVER_NAME": tc.env}
			r := newReporter(func(k string) string { return env[k] }, errsummary.New(now), now)
			if r == nil || r.Name != tc.want {
				t.Fatalf("reporter = %+v, want name %q", r, tc.want)
			}
		})
	}
}

func TestConnectReportReadsFromTheStore(t *testing.T) {
	ctx := context.Background()
	st := storetest.NewFake()
	t0 := time.Date(2026, 12, 6, 10, 0, 0, 0, time.UTC)
	for i, s := range []store.Share{
		{Code: "abc123", Kind: "episode", FeedURL: "https://f.example/a.xml", EpisodeGUID: "g", Title: "Ep", PodcastTitle: "Show"},
		{Code: "def456", Kind: "radio", StationID: "curated:x", Title: "Radio"},
	} {
		if _, _, err := st.UpsertShare(ctx, s, t0.Add(time.Duration(i)*time.Hour)); err != nil {
			t.Fatal(err)
		}
	}
	rep := &errsummary.Reporter{}
	connectReport(rep, st, "share.example.org")
	if rep.ShareHost != "share.example.org" || rep.ShareTotal == nil || rep.ActiveAccounts == nil || rep.RecentShares == nil {
		t.Fatalf("reporter = %+v", rep)
	}
	if rep.DatabaseSize != nil {
		t.Error("the fake has no database size")
	}
	if n, err := rep.ShareTotal(ctx); err != nil || n != 2 {
		t.Errorf("total = %d, %v", n, err)
	}
	got, err := rep.RecentShares(ctx, t0.Add(30*time.Minute), 5)
	if err != nil || len(got) != 1 || got[0] != (errsummary.Shared{Kind: "radio", Title: "Radio", Code: "def456"}) {
		t.Errorf("recent = %+v, %v", got, err)
	}
	if n, err := rep.ActiveAccounts(ctx, t0); err != nil || n != 0 {
		t.Errorf("active = %d, %v", n, err)
	}

	none := &errsummary.Reporter{}
	connectReport(none, nil, "")
	if none.ShareTotal != nil || none.ActiveAccounts != nil || none.RecentShares != nil || none.DatabaseSize != nil {
		t.Errorf("no store must leave every reader off: %+v", none)
	}
}
