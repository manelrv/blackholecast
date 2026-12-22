package httpapi_test

import (
	"bytes"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/httpapi"
)

const searchPath = "/v1/search/podcasts?q=x"

func TestAppTokensParsesTheList(t *testing.T) {
	cases := []struct {
		in   string
		want []string
	}{
		{"", nil},
		{" , ,, ", nil},
		{"one", []string{"one"}},
		{" new , old ", []string{"new", "old"}},
		{",new,,old,", []string{"new", "old"}},
	}
	for _, c := range cases {
		got := httpapi.AppTokens(c.in)
		if strings.Join(got, "|") != strings.Join(c.want, "|") || len(got) != len(c.want) {
			t.Errorf("AppTokens(%q) = %q, want %q", c.in, got, c.want)
		}
	}
}

func TestTwoAppTokensAreBothAccepted(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken("new-token,old-token"))
	for _, tok := range []string{"new-token", "old-token"} {
		if rec := doWith(h, searchPath, "", map[string]string{"X-App-Token": tok}); rec.Code != 200 {
			t.Errorf("%q = %d, want 200", tok, rec.Code)
		}
	}
	rec := doWith(h, searchPath, "", map[string]string{"X-App-Token": "third-token"})
	if rec.Code != 401 || errorCode(t, rec) != "unauthorized" {
		t.Errorf("third value = %d %q, want 401 unauthorized", rec.Code, rec.Body.String())
	}
	for _, bad := range []string{"new-token,old-token", "new-token,", "new-toke", "old-token2", " new-token"} {
		if rec := doWith(h, searchPath, "", map[string]string{"X-App-Token": bad}); rec.Code != 401 {
			t.Errorf("%q = %d, want 401", bad, rec.Code)
		}
	}
	if rec := doWith(h, searchPath, "", nil); rec.Code != 401 {
		t.Errorf("missing = %d, want 401", rec.Code)
	}
	if rec := doWith(h, "/health", "", nil); rec.Code != 200 {
		t.Errorf("/health = %d, want 200", rec.Code)
	}
	if rec := doWith(h, "/x/../v1/other", "", nil); rec.Code != 401 {
		t.Errorf("dot-segment path without token = %d, want 401", rec.Code)
	}
}

func TestAppTokenListIgnoresSpacesAndEmptyEntries(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(" new-token ,, old-token , "))
	for _, tok := range []string{"new-token", "old-token"} {
		if rec := doWith(h, searchPath, "", map[string]string{"X-App-Token": tok}); rec.Code != 200 {
			t.Errorf("%q = %d, want 200", tok, rec.Code)
		}
	}
	// An empty entry never matches an empty header.
	if rec := doWith(h, searchPath, "", map[string]string{"X-App-Token": ""}); rec.Code != 401 {
		t.Errorf("empty header = %d, want 401", rec.Code)
	}
}

func TestAppTokenListWithNoEntryBehavesAsUnset(t *testing.T) {
	for _, v := range []string{"", " ", ",", " , ,, "} {
		h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken(v))
		if rec := doWith(h, searchPath, "", nil); rec.Code != 200 {
			t.Errorf("%q: status = %d, want 200", v, rec.Code)
		}
	}
}

func TestRepeatedHeaderIsRefusedWithAList(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken("new-token,old-token"))
	req := httptest.NewRequest(http.MethodGet, searchPath, nil)
	req.Header.Add("X-App-Token", "new-token")
	req.Header.Add("X-App-Token", "old-token")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != 401 {
		t.Errorf("two valid headers = %d, want 401", rec.Code)
	}
}

func TestRotationLogsHaveNoTokenOrLength(t *testing.T) {
	var buf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&buf, &slog.HandlerOptions{Level: slog.LevelDebug}))
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithAppToken("new-token-aaaa,old-token-bbbbbb"), httpapi.WithLogger(logger))
	doWith(h, searchPath, "", map[string]string{"X-App-Token": "new-token-aaaa"})
	doWith(h, searchPath, "", map[string]string{"X-App-Token": "old-token-bbbbbb"})
	doWith(h, searchPath, "", map[string]string{"X-App-Token": "wrong-value-cccc"})
	doWith(h, searchPath, "", nil)
	out := buf.String()
	if !strings.Contains(out, "app token rejected") {
		t.Fatalf("no rejection line: %q", out)
	}
	for _, leak := range []string{"new-token-aaaa", "old-token-bbbbbb", "wrong-value-cccc", "length", "len="} {
		if strings.Contains(out, leak) {
			t.Errorf("log contains %q: %q", leak, out)
		}
	}
}

func TestAcceptedRequestsAreCountedPerTokenPosition(t *testing.T) {
	c := errsummary.New(func() time.Time { return time.Date(2026, 12, 22, 7, 0, 0, 0, time.UTC) })
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithStats(c),
		httpapi.WithAppToken("new-token, old-token"))
	for i := 0; i < 3; i++ {
		doWith(h, searchPath, "", map[string]string{"X-App-Token": "new-token"})
	}
	doWith(h, searchPath, "", map[string]string{"X-App-Token": "old-token"})
	doWith(h, searchPath, "", map[string]string{"X-App-Token": "wrong"}) // not accepted: not counted
	doWith(h, "/health", "", nil)                                        // open, not counted
	s := c.SnapshotAndReset()
	if s.AppTokenCount != 2 || s.AppTokenUse[1] != 3 || s.AppTokenUse[2] != 1 || len(s.AppTokenUse) != 2 {
		t.Errorf("count = %d, use = %v", s.AppTokenCount, s.AppTokenUse)
	}
}

func TestSingleTokenCountsNothingToShow(t *testing.T) {
	c := errsummary.New(time.Now)
	h := httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{}), httpapi.WithStats(c), httpapi.WithAppToken(testToken))
	doWith(h, searchPath, "", map[string]string{"X-App-Token": testToken})
	s := c.SnapshotAndReset()
	if s.AppTokenCount > 1 {
		t.Errorf("AppTokenCount = %d, want at most 1", s.AppTokenCount)
	}
}

// Only ASCII spaces and tabs around an entry are trimmed (what a person types
// around the commas); any other character, such as a no-break space, is part
// of the token, as it was before lists existed.
func TestAppTokensTrimOnlyASCIISpaceAndTab(t *testing.T) {
	nbsp := " tok "
	if got := httpapi.AppTokens(nbsp); len(got) != 1 || got[0] != nbsp {
		t.Errorf("AppTokens(%q) = %q, want the value unchanged", nbsp, got)
	}
	if got := httpapi.AppTokens(" \ta\t , b "); len(got) != 2 || got[0] != "a" || got[1] != "b" {
		t.Errorf("ASCII spaces and tabs: %q, want [a b]", got)
	}
}
