package httpapi_test

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/mailer"
)

func fixedNow() time.Time { return t0 }

func statsEnv(t *testing.T, opts ...httpapi.Option) (*env, *errsummary.Counters) {
	t.Helper()
	c := errsummary.New(fixedNow)
	return newEnv(t, append([]httpapi.Option{httpapi.WithStats(c)}, opts...)...), c
}

func TestStatsCountRequestsAndStatusesThroughTheRealHandler(t *testing.T) {
	e, c := statsEnv(t, httpapi.WithAppToken("tok"))
	hdr := map[string]string{"X-App-Token": "tok"}
	e.call("GET", "/health", nil, nil)                                // 200
	e.call("POST", "/v1/sync", "{}", hdr)                             // 401 (no bearer)
	e.call("GET", "/v1/search/podcasts?q=a@example.com", nil, hdr)    // 503: no searcher
	e.call("POST", "/v1/auth/code", `{"email":"a@example.com"}`, nil) // 401: app token missing

	s := c.SnapshotAndReset()
	if s.Requests != 4 {
		t.Errorf("requests = %d", s.Requests)
	}
	if got := s.Status["sync"]; got["4xx"] != 1 || got["401"] != 1 {
		t.Errorf("sync = %v", got)
	}
	if got := s.Status["search"]; got["5xx"] != 1 || got["503"] != 1 {
		t.Errorf("search = %v", got)
	}
	if got := s.Status["auth"]; got["4xx"] != 1 || got["401"] != 1 {
		t.Errorf("auth = %v", got)
	}
	if s.TokenRejections != 1 {
		t.Errorf("token rejections = %d, want 1", s.TokenRejections)
	}
}

func TestStatsCountMailFailuresByCategory(t *testing.T) {
	c := errsummary.New(fixedNow)
	e := newEnv(t, httpapi.WithStats(c))
	e.mail.err = &mailer.Error{Kind: "status", Status: 403, Name: "validation_error"}
	e.requestCode("a@example.com")
	e.mail.err = &mailer.Error{Kind: "network"}
	e.requestCode("b@example.com")
	e.mail.err = errors.New("something with b@example.com inside")
	e.requestCode("c@example.com")
	s := c.SnapshotAndReset()
	if s.MailFailures["status"] != 1 || s.MailFailures["network"] != 1 || s.MailFailures["other"] != 1 || len(s.MailFailures) != 3 {
		t.Errorf("mail failures = %v", s.MailFailures)
	}
}

func TestStatsCountStoreErrorsByOperation(t *testing.T) {
	c := errsummary.New(fixedNow)
	e := newEnv(t, httpapi.WithStats(c))
	e.st.FailNext(errors.New("driver: password=hunter2"))
	e.requestCode("a@example.com")
	s := c.SnapshotAndReset()
	if len(s.StoreErrors) != 1 {
		t.Fatalf("store errors = %v", s.StoreErrors)
	}
	for op, n := range s.StoreErrors {
		if n != 1 || op == "" {
			t.Errorf("store errors = %v", s.StoreErrors)
		}
	}
	if s.Status["auth"]["500"] != 1 {
		t.Errorf("auth statuses = %v", s.Status["auth"])
	}
}

func TestStatsReportHasNoRequestDetails(t *testing.T) {
	e, c := statsEnv(t, httpapi.WithAppToken("tok"))
	e.call("GET", "/v1/transcripts/secret-id-123?token=abc&email=a@example.com", nil, nil)
	_, body := errsummary.Format(c.SnapshotAndReset(), "v", t0, t0)
	for _, bad := range []string{"secret-id", "abc", "example.com", "?"} {
		if strings.Contains(body, bad) {
			t.Errorf("report contains %q: %s", bad, body)
		}
	}
}

func TestWithoutStatsTheHandlerWorksAsBefore(t *testing.T) {
	e := newEnv(t)
	e.mail.err = context.DeadlineExceeded
	e.requestCode("a@example.com") // must not panic on nil counters
}
