package httpapi_test

import (
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
)

const reviewCode = "482913"

func reviewEnv(t *testing.T) *env {
	t.Helper()
	opt, err := httpapi.ReviewAccount(" Review@Example.COM ", reviewCode)
	if err != nil {
		t.Fatalf("ReviewAccount: %v", err)
	}
	return newEnv(t, opt)
}

func (e *env) exchange(email, code string) *httptest.ResponseRecorder {
	return e.call("POST", "/v1/auth/token", map[string]string{"email": email, "code": code, "device_name": "Pixel"}, nil)
}

func TestReviewAccountSignsInWithTheFixedCodeAndSendsNoEmail(t *testing.T) {
	e := reviewEnv(t)
	rec := e.requestCode("review@example.com")
	if rec.Code != 202 || rec.Body.Len() != 0 {
		t.Fatalf("code request = %d %q, want 202 and no body", rec.Code, rec.Body)
	}
	if n := e.mail.count(); n != 0 {
		t.Fatalf("emails sent = %d, want 0 for the review account", n)
	}
	got := e.exchange("REVIEW@example.com", reviewCode)
	if got.Code != 200 {
		t.Fatalf("token exchange = %d %s", got.Code, got.Body)
	}
	tok := decode[tokenResp](t, got)
	if tok.AccessToken == "" || tok.RefreshToken == "" || tok.User.Email != "review@example.com" {
		t.Errorf("token response = %+v", tok)
	}
	if rec := e.call("GET", "/v1/account", nil, bearer(tok.AccessToken)); rec.Code != 200 {
		t.Errorf("account with the review token = %d %s", rec.Code, rec.Body)
	}
	logs := e.logs.String()
	if !strings.Contains(logs, "review account code issued") {
		t.Errorf("no log line for the review code: %q", logs)
	}
	if strings.Contains(logs, "review@example.com") || strings.Contains(logs, reviewCode) {
		t.Errorf("logs contain the review email or code: %q", logs)
	}
}

func TestReviewCodeNeedsACodeRequestAndExpires(t *testing.T) {
	t.Run("no code requested", func(t *testing.T) {
		e := reviewEnv(t)
		e.wantError(e.exchange("review@example.com", reviewCode), 400, "invalid_code")
	})
	t.Run("expired after 10 minutes", func(t *testing.T) {
		e := reviewEnv(t)
		e.requestCode("review@example.com")
		e.clock.advance(10 * time.Minute)
		e.wantError(e.exchange("review@example.com", reviewCode), 400, "code_expired")
	})
	t.Run("used once", func(t *testing.T) {
		e := reviewEnv(t)
		e.requestCode("review@example.com")
		if got := e.exchange("review@example.com", reviewCode); got.Code != 200 {
			t.Fatalf("first exchange = %d %s", got.Code, got.Body)
		}
		e.wantError(e.exchange("review@example.com", reviewCode), 400, "invalid_code")
	})
}

func TestReviewAccountKeepsTheAttemptAndRateLimits(t *testing.T) {
	t.Run("wrong attempts", func(t *testing.T) {
		e := reviewEnv(t)
		e.requestCode("review@example.com")
		for i := 1; i <= 4; i++ {
			e.wantError(e.exchange("review@example.com", "000000"), 400, "invalid_code")
		}
		e.wantError(e.exchange("review@example.com", "000000"), 429, "too_many_attempts")
		e.wantError(e.exchange("review@example.com", reviewCode), 429, "too_many_attempts") // burned: even the right one
		if _, _, sessions, _ := e.st.Counts(); sessions != 0 {
			t.Error("a session was opened")
		}
	})
	t.Run("per-email code requests", func(t *testing.T) {
		e := reviewEnv(t)
		for i := 0; i < 5; i++ {
			if rec := e.requestCode("review@example.com"); rec.Code != 202 {
				t.Fatalf("request %d = %d %s", i+1, rec.Code, rec.Body)
			}
		}
		e.wantError(e.requestCode("review@example.com"), 429, "rate_limited")
	})
}

func TestReviewCodeOnlyWorksForTheReviewEmail(t *testing.T) {
	e := reviewEnv(t)
	if rec := e.requestCode("ana@example.com"); rec.Code != 202 {
		t.Fatalf("code request = %d %s", rec.Code, rec.Body)
	}
	if n := e.mail.count(); n != 1 || e.mail.last(t).To != "ana@example.com" {
		t.Fatalf("other accounts still get their code by email: sent %d", n)
	}
	if e.mail.lastCode(t) == reviewCode {
		t.Skip("the random code happens to equal the review code")
	}
	e.wantError(e.exchange("ana@example.com", reviewCode), 400, "invalid_code")
}

func TestReviewAccountRejectsInvalidSettings(t *testing.T) {
	for name, tc := range map[string][2]string{
		"bad email":          {"not-an-email", reviewCode},
		"empty email":        {"", reviewCode},
		"five digits":        {"review@example.com", "12345"},
		"letters":            {"review@example.com", "12345a"},
		"spaces in the code": {"review@example.com", " 482913"},
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := httpapi.ReviewAccount(tc[0], tc[1]); err == nil {
				t.Errorf("ReviewAccount(%q, %q) accepted", tc[0], tc[1])
			}
		})
	}
}
