package httpapi_test

import (
	"context"
	"errors"
	"fmt"
	"net/http/httptest"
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

func TestStatsCountNewAccountsOnlyForFirstSignIns(t *testing.T) {
	e, c := statsEnv(t)
	e.signIn("a@example.com", "one")
	e.signIn("a@example.com", "two") // the same account again
	e.signIn("b@example.com", "one")
	e.requestCode("c@example.com")
	e.call("POST", "/v1/auth/token", map[string]string{"email": "c@example.com", "code": "000000", "device_name": "d"}, nil) // wrong code
	if got := c.SnapshotAndReset().NewAccounts; got != 2 {
		t.Errorf("new accounts = %d, want 2", got)
	}
	e.clock.t = e.clock.t.Add(48 * time.Hour)
	e.signIn("a@example.com", "three") // known long ago
	if got := c.SnapshotAndReset().NewAccounts; got != 0 {
		t.Errorf("new accounts after a later sign in = %d, want 0", got)
	}
}

func TestStatsCountDeletedAccountsOnlyWhenDeleted(t *testing.T) {
	e, c := statsEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.st.FailAfter(1, errors.New("boom")) // authenticate passes, the delete fails
	if rec := e.call("DELETE", "/v1/account", nil, bearer(tok)); rec.Code != 500 {
		t.Fatalf("failing delete = %d", rec.Code)
	}
	if got := c.SnapshotAndReset().DeletedAccounts; got != 0 {
		t.Errorf("deleted after a failure = %d, want 0", got)
	}
	if rec := e.call("DELETE", "/v1/account", nil, bearer(tok)); rec.Code != 204 {
		t.Fatalf("delete = %d", rec.Code)
	}
	e.call("DELETE", "/v1/account", nil, bearer(tok)) // 401, already gone
	if got := c.SnapshotAndReset().DeletedAccounts; got != 1 {
		t.Errorf("deleted = %d, want 1", got)
	}
}

func TestStatsCountSubmissionOutcomes(t *testing.T) {
	f := &fakeSubmitter{known: map[string]bool{"https://a.example/known.xml": true}}
	e, c := statsEnv(t, httpapi.WithSubmitter(f))
	tok := e.signIn("a@example.com", "d").AccessToken
	snap := func() map[string]int { return c.SnapshotAndReset().Submissions }
	check := func(name string, got map[string]int, sub, add, ref int) {
		t.Helper()
		if got[errsummary.Submitted] != sub || got[errsummary.Added] != add || got[errsummary.Refused] != ref {
			t.Errorf("%s: %v, want %d submitted, %d added, %d refused", name, got, sub, add, ref)
		}
	}
	wantStatus(t, e.submit(tok, "https://a.example/known.xml"), "known")
	check("known", snap(), 1, 0, 0)
	wantStatus(t, e.submit(tok, "https://a.example/new.xml"), "submitted")
	check("added", snap(), 1, 1, 0)
	wantStatus(t, e.submit(tok, "https://a.example/new.xml"), "submitted") // answered from the cache
	check("cached", snap(), 1, 0, 0)
	e.wantError(e.submit(tok, "ftp://nope"), 400, "invalid_request")
	check("invalid url", snap(), 0, 0, 0)
	f.addErr = errors.New("boom")
	e.wantError(e.submit(tok, "https://a.example/fail.xml"), 503, "submission_unavailable")
	check("upstream failure", snap(), 1, 0, 1)
	f.addErr = nil
	for i := 0; i < 20; i++ {
		e.submit(tok, fmt.Sprintf("https://a.example/n%d.xml", i))
	}
	c.SnapshotAndReset()
	e.wantError(e.submit(tok, "https://a.example/over.xml"), 429, "rate_limited")
	check("limited", snap(), 1, 0, 1)
	e.call("POST", "/v1/podcasts/submit", submitBody("https://a.example/x.xml"), nil) // no token
	check("unauthorized", snap(), 0, 0, 0)
}

func TestStatsCountSubmissionsOnlyWhenConfigured(t *testing.T) {
	e, c := statsEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.submit(tok, "https://a.example/x.xml"), 503, "submission_unavailable")
	if got := c.SnapshotAndReset().Submissions; len(got) != 0 {
		t.Errorf("submissions = %v, want none", got)
	}
}

func TestStatsTimeShareHostPagesInTheSharesGroup(t *testing.T) {
	c := errsummary.New(fixedNow)
	h := shareSite(newShares(), httpapi.WithStats(c))
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest("GET", "/nosuchcode", nil))
	s := c.SnapshotAndReset()
	if s.Latency["shares"].Count() != 1 || s.Requests != 1 || len(s.Latency) != 1 {
		t.Errorf("snapshot = %+v", s)
	}
}

func TestStatsCountGroupsOnlyForTheRealRoutes(t *testing.T) {
	e, c := statsEnv(t)
	e.call("GET", "/v1/radio/stations/known-id/non-route", nil, nil)
	e.call("GET", "/v1/radio/search/extra", nil, nil)
	e.call("GET", "/v1/search/podcasts/extra", nil, nil)
	e.call("POST", "/v1/sync/extra", "{}", nil)
	e.call("GET", "/v1/discover/trending/extra", nil, nil)
	if s := c.SnapshotAndReset(); len(s.Usage) != 0 || s.SyncRequests != 0 || s.Requests != 5 {
		t.Errorf("unmatched paths counted: %+v", s)
	}
	e.call("GET", "/v1/radio/stations/known-id", nil, nil)
	e.call("GET", "/v1/radio/search?q=x", nil, nil)
	e.call("GET", "/v1/search/podcasts?q=x", nil, nil)
	e.call("POST", "/v1/sync", "{}", nil)
	e.call("GET", "/v1/discover/trending", nil, nil)
	s := c.SnapshotAndReset()
	if s.SyncRequests != 1 || s.Usage["radio.station"] != 1 || s.Usage["radio.search"] != 1 || s.Usage["search"] != 1 || s.Usage["discover.trending"] != 1 {
		t.Errorf("real routes: %+v", s)
	}
}
