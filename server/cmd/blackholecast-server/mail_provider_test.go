package main

import (
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/store/storetest"
)

// stubProviders replaces both provider constructors and reports which one
// main used, with the credential and sender it passed.
func stubProviders(t *testing.T) (m *recordingMailer, used, gotKey, gotFrom *string) {
	t.Helper()
	m, used, gotKey, gotFrom = &recordingMailer{}, new(string), new(string), new(string)
	prevR, prevL := newMailer, newLettermintMailer
	newMailer = func(key, from string) mailer.Mailer { *used, *gotKey, *gotFrom = "resend", key, from; return m }
	newLettermintMailer = func(key, from string) mailer.Mailer { *used, *gotKey, *gotFrom = "lettermint", key, from; return m }
	t.Cleanup(func() { newMailer, newLettermintMailer = prevR, prevL })
	return
}

func TestMailProviderSelection(t *testing.T) {
	const resendKey, lmToken = "re_fake_test_value", "lm_fake_test_token"
	for name, tc := range map[string]struct {
		env              map[string]string
		wantUsed         string
		wantKey          string
		wantFrom         string
		wantLog, wantNot []string
	}{
		"unset uses Resend": {
			map[string]string{"RESEND_API_KEY": resendKey}, "resend", resendKey, defaultMailFrom,
			[]string{"mail provider", "resend"}, []string{"are both set"},
		},
		"Lettermint set": {
			map[string]string{"LETTERMINT_API_TOKEN": lmToken}, "lettermint", lmToken, defaultMailFrom,
			[]string{"mail provider", "lettermint"}, []string{"RESEND_API_KEY"},
		},
		"both: Lettermint wins and says so": {
			map[string]string{"LETTERMINT_API_TOKEN": lmToken, "RESEND_API_KEY": resendKey}, "lettermint", lmToken, defaultMailFrom,
			[]string{"lettermint", "LETTERMINT_API_TOKEN and RESEND_API_KEY are both set"}, nil,
		},
		"token trimmed, MAIL_FROM kept": {
			map[string]string{"LETTERMINT_API_TOKEN": "  " + lmToken + "\n", "MAIL_FROM": " Me <me@example.org>\n"}, "lettermint", lmToken, "Me <me@example.org>",
			nil, nil,
		},
		"blank token falls back to Resend": {
			map[string]string{"LETTERMINT_API_TOKEN": " \n", "RESEND_API_KEY": resendKey}, "resend", resendKey, defaultMailFrom,
			nil, nil,
		},
	} {
		t.Run(name, func(t *testing.T) {
			logs := captureLogs(t)
			m, used, gotKey, gotFrom := stubProviders(t)
			h := newHandler(func(k string) string { return tc.env[k] }, httpapi.WithStore(storetest.NewFake()))
			if rec := send(h, "POST", "/v1/auth/code", `{"email":"a@example.com"}`, nil); rec.Code != 202 {
				t.Fatalf("code request = %d %s", rec.Code, rec.Body)
			}
			if *used != tc.wantUsed || *gotKey != tc.wantKey || *gotFrom != tc.wantFrom {
				t.Errorf("used %q key %q from %q; want %q %q %q", *used, *gotKey, *gotFrom, tc.wantUsed, tc.wantKey, tc.wantFrom)
			}
			if len(m.msgs) != 1 {
				t.Errorf("messages = %d", len(m.msgs))
			}
			for _, w := range tc.wantLog {
				if !strings.Contains(logs.String(), w) {
					t.Errorf("logs lack %q: %s", w, logs)
				}
			}
			for _, w := range tc.wantNot {
				if strings.Contains(logs.String(), w) {
					t.Errorf("logs contain %q: %s", w, logs)
				}
			}
			for _, secret := range []string{resendKey, lmToken} {
				if strings.Contains(logs.String(), secret) {
					t.Errorf("logs contain a mail credential: %s", logs)
				}
			}
		})
	}
}

func TestLettermintTokenAloneEnablesTheReport(t *testing.T) {
	captureLogs(t)
	_, used, key, _ := stubProviders(t)
	env := map[string]string{"LETTERMINT_API_TOKEN": "lm_fake_test_token", "BLACKHOLECAST_REPORT_EMAIL": "ops@example.org"}
	rep := newReporter(func(k string) string { return env[k] }, errsummary.New(time.Now), time.Now)
	if rep == nil || rep.Mailer == nil {
		t.Fatal("report disabled although Lettermint is configured")
	}
	if *used != "lettermint" || *key != "lm_fake_test_token" {
		t.Errorf("report mailer = %q %q", *used, *key)
	}
}

func TestStartupWarnsWhenNoMailProviderIsSet(t *testing.T) {
	logs := captureLogs(t)
	newHandler(func(string) string { return "" }, httpapi.WithStore(storetest.NewFake()))
	for _, w := range []string{"LETTERMINT_API_TOKEN", "RESEND_API_KEY"} {
		if !strings.Contains(logs.String(), w) {
			t.Errorf("warning lacks %s: %s", w, logs)
		}
	}
}
