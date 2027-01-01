package httpapi_test

import (
	"context"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
)

func TestVerifierReviewAddressWindows(t *testing.T) {
	for _, backend := range []string{"fake", "postgres"} {
		t.Run(backend, func(t *testing.T) {
			for _, tc := range []struct {
				name, email string
				review      bool
				hour, day   int
			}{
				{"review", "review@example.com", true, 10, 30},
				{"other", "other@example.com", true, 5, 10},
				{"disabled", "review@example.com", false, 5, 10},
			} {
				t.Run(tc.name, func(t *testing.T) {
					counters := errsummary.New(func() time.Time { return t0 })
					opts := []httpapi.Option{httpapi.WithStats(counters)}
					if tc.review {
						opt, err := httpapi.ReviewAccount("Review@Example.COM", reviewCode)
						if err != nil {
							t.Fatal(err)
						}
						opts = append(opts, opt)
					}
					if backend == "postgres" {
						p, err := store.Open(context.Background(), pgtest.SchemaURL(t))
						if err != nil {
							t.Fatal(err)
						}
						t.Cleanup(p.Close)
						opts = append(opts, httpapi.WithStore(p))
					}
					e := newEnv(t, opts...)
					request := func(email string, peer int) *httptest.ResponseRecorder {
						r := httptest.NewRequest("POST", "/v1/auth/code", strings.NewReader(fmt.Sprintf(`{"email":%q}`, email)))
						r.RemoteAddr = fmt.Sprintf("192.0.2.%d:8000", peer)
						w := httptest.NewRecorder()
						e.h.ServeHTTP(w, r)
						return w
					}
					accepted := func(email string, n int) {
						t.Helper()
						if w := request(email, 1+n%2); w.Code != 202 || w.Body.Len() != 0 {
							t.Fatalf("issuance %d: %d %q, want empty 202", n, w.Code, w.Body)
						}
					}
					refused := func(peer int, retry string) {
						t.Helper()
						_, before, _, _ := e.st.Counts()
						w := request(tc.email, peer)
						if w.Code != 429 || w.Header().Get("Retry-After") != retry || w.Body.String() != "{\"error\":{\"code\":\"rate_limited\",\"message\":\"too many requests\"}}\n" {
							t.Fatalf("refusal: %d %q Retry-After=%q, want 429 rate_limited Retry-After=%s", w.Code, w.Body, w.Header().Get("Retry-After"), retry)
						}
						if _, after, _, _ := e.st.Counts(); backend == "fake" && after != before {
							t.Fatal("refusal added a code row")
						}
					}
					for i := 1; i <= tc.day; i++ {
						if i > 1 && (i-1)%tc.hour == 0 {
							e.clock.advance(time.Hour)
						}
						email := tc.email
						if i == 6 {
							email = " " + strings.ToUpper(email) + " "
						}
						accepted(email, i)
						if i == tc.hour {
							refused(3, "3600")
						}
						if i == tc.day && tc.name == "review" {
							if w := e.exchange(tc.email, reviewCode); w.Code != 200 {
								t.Fatalf("review sign-in: %d", w.Code)
							}
						}
					}
					e.clock.advance(time.Hour)
					if tc.day == 30 {
						refused(4, "75600")
					} else {
						refused(4, "79200")
					}
					e.clock.advance(t0.Add(24 * time.Hour).Sub(e.clock.now()))
					accepted(tc.email, tc.day+1)
					wantMail := tc.day + 1
					if tc.name == "review" {
						wantMail = 0
					}
					if e.mail.count() != wantMail {
						t.Errorf("mail count=%d, want %d", e.mail.count(), wantMail)
					}
					snap := counters.SnapshotAndReset()
					if snap.LoginCodesRefusedAddress != 2 || snap.LoginCodesSent != wantMail || snap.LoginCodesRefusedGlobal != 0 {
						t.Errorf("unexpected login counters: sent=%d address=%d global=%d", snap.LoginCodesSent, snap.LoginCodesRefusedAddress, snap.LoginCodesRefusedGlobal)
					}
				})
			}
		})
	}
}

func TestVerifierReviewMailCap(t *testing.T) {
	e := reviewEnv(t)
	setStoreLoginMailCap(t, e.st, 1)
	if w := e.requestCode("review@example.com"); w.Code != 202 {
		t.Fatalf("review with empty cap: %d", w.Code)
	}
	if w := e.requestCode("other@example.com"); w.Code != 202 {
		t.Fatalf("review counted against the mail cap: %d", w.Code)
	}
	e.wantError(e.requestCode("third@example.com"), 429, "login_mail_limit")
	e.clock.advance(time.Minute)
	if w := e.requestCode("review@example.com"); w.Code != 202 || e.mail.count() != 1 {
		t.Fatalf("review with exhausted cap: HTTP %d, mail=%d", w.Code, e.mail.count())
	}
	e.clock.advance(time.Second)
	for i := 1; i <= 4; i++ {
		e.wantError(e.exchange("review@example.com", "000000"), 400, "invalid_code")
	}
	e.wantError(e.exchange("review@example.com", "000000"), 429, "too_many_attempts")
	if l := e.logs.String(); strings.Contains(l, "review@example.com") || strings.Contains(l, reviewCode) {
		t.Error("review credentials were logged")
	}
}

func TestVerifierReviewPriorCodeRemainsValid(t *testing.T) {
	e := reviewEnv(t)
	e.clock.advance(-time.Second)
	if w := e.requestCode("review@example.com"); w.Code != 202 {
		t.Fatalf("initial request: %d", w.Code)
	}
	e.clock.advance(time.Second)
	for i := 1; i <= 4; i++ {
		e.wantError(e.exchange("review@example.com", "000000"), 400, "invalid_code")
	}
	if w := e.exchange("review@example.com", reviewCode); w.Code != 200 {
		t.Fatalf("prior code with four wrong attempts before expiry: %d", w.Code)
	}
}

func TestVerifierReviewKeepsDefaultIPBudget(t *testing.T) {
	e := reviewEnv(t)
	for i := 1; i <= 20; i++ {
		e.wantError(e.requestCode("not-an-email"), 400, "invalid_request")
	}
	w := e.requestCode("review@example.com")
	e.wantError(w, 429, "rate_limited")
	if got := w.Header().Get("Retry-After"); got != "3600" {
		t.Fatalf("IP Retry-After=%q, want 3600", got)
	}
	e.clock.advance(time.Hour)
	if w := e.requestCode("review@example.com"); w.Code != 202 {
		t.Fatalf("new hour: review request %d", w.Code)
	}
}
