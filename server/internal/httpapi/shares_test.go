package httpapi_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"regexp"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/storetest"
)

const shareHost = "share.example.test"

var codeRE = regexp.MustCompile(`^[a-z0-9]{8,10}$`)

// recShares counts the writes the handler makes and can refuse the first
// proposed codes (ErrCodeTaken) or fail.
type recShares struct {
	store.ShareStore
	upserts   atomic.Int32
	taken     atomic.Int32 // the next n upserts of a new item answer ErrCodeTaken
	err       error
	proposals []string
}

func (r *recShares) UpsertShare(ctx context.Context, s store.Share, now time.Time) (store.Share, bool, error) {
	return r.upsert(ctx, s, now, false)
}

// UpsertShareCapped is what the handler calls (the daily cap, S5).
func (r *recShares) UpsertShareCapped(ctx context.Context, s store.Share, now time.Time) (store.Share, bool, error) {
	return r.upsert(ctx, s, now, true)
}

func (r *recShares) upsert(ctx context.Context, s store.Share, now time.Time, capped bool) (store.Share, bool, error) {
	r.upserts.Add(1)
	r.proposals = append(r.proposals, s.Code)
	if r.err != nil {
		return store.Share{}, false, r.err
	}
	if r.taken.Load() > 0 {
		r.taken.Add(-1)
		return store.Share{}, false, store.ErrCodeTaken
	}
	if capped {
		return r.ShareStore.UpsertShareCapped(ctx, s, now)
	}
	return r.ShareStore.UpsertShare(ctx, s, now)
}

func newShares() *recShares { return &recShares{ShareStore: storetest.NewFake()} }

func shareAPI(s store.ShareStore, opts ...httpapi.Option) http.Handler {
	all := []httpapi.Option{
		httpapi.WithShares(s), httpapi.WithShareHost(shareHost),
		httpapi.WithRateLimit(1000, time.Minute),
		httpapi.WithShareLimits(httpapi.ShareLimits{Create: 1000, CreateWindow: time.Hour, View: 1000, ViewWindow: time.Minute}),
	}
	return httpapi.NewHandler(append(all, opts...)...)
}

func postShare(h http.Handler, body, remote string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, "/v1/shares", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if remote != "" {
		req.RemoteAddr = remote
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func episodeBody(mod func(m map[string]any)) string {
	m := map[string]any{
		"kind": "episode", "feedUrl": "https://feeds.example.com/show.xml", "episodeGuid": "ep-42",
		"title": "The one about black holes", "podcastTitle": "Space Talk",
		"imageUrl": "https://cdn.example.com/cover.jpg", "description": "A short plain-text summary.",
	}
	if mod != nil {
		mod(m)
	}
	b, _ := json.Marshal(m)
	return string(b)
}

func decodeShare(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var m map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &m); err != nil {
		t.Fatalf("body %q: %v", rec.Body, err)
	}
	return m
}

func TestShareCreateIsIdempotentAndRefreshesTheMetadata(t *testing.T) {
	s := newShares()
	h := shareAPI(s)

	first := postShare(h, episodeBody(nil), "")
	if first.Code != http.StatusCreated || first.Header().Get("Content-Type") != "application/json" {
		t.Fatalf("first: %d %q %s", first.Code, first.Header().Get("Content-Type"), first.Body)
	}
	a := decodeShare(t, first)
	code, _ := a["code"].(string)
	if !codeRE.MatchString(code) || a["url"] != "https://"+shareHost+"/"+code {
		t.Fatalf("code %q url %v", code, a["url"])
	}

	again := postShare(h, episodeBody(func(m map[string]any) {
		m["title"], m["description"], m["imageUrl"] = "A new title", "New text", "https://cdn.example.com/new.png"
	}), "")
	if again.Code != http.StatusOK {
		t.Fatalf("repeat: %d %s", again.Code, again.Body)
	}
	b := decodeShare(t, again)
	if b["code"] != code || b["title"] != "A new title" || b["description"] != "New text" || b["imageUrl"] != "https://cdn.example.com/new.png" {
		t.Errorf("repeat = %v", b)
	}
	got := decodeShare(t, do(h, "/v1/shares/"+code, ""))
	if got["title"] != "A new title" {
		t.Errorf("GET after refresh = %v", got)
	}

	other := decodeShare(t, postShare(h, episodeBody(func(m map[string]any) { m["episodeGuid"] = "ep-43" }), ""))
	if other["code"] == code {
		t.Error("another episode got the same code")
	}
}

func TestShareCreatePodcastAndRadio(t *testing.T) {
	h := shareAPI(newShares())
	pod := postShare(h, `{"kind":"podcast","feedUrl":"https://feeds.example.com/show.xml","podcastGuid":"pg-1","title":"Space Talk"}`, "")
	radio := postShare(h, `{"kind":"radio","stationId":"curated:rne","title":"RNE"}`, "")
	uuid := postShare(h, `{"kind":"radio","stationId":"960e57c5-0601-11e8-ae97-52543be04c81","title":"Some FM"}`, "")
	for name, rec := range map[string]*httptest.ResponseRecorder{"podcast": pod, "radio": radio, "uuid": uuid} {
		if rec.Code != http.StatusCreated {
			t.Errorf("%s: %d %s", name, rec.Code, rec.Body)
		}
	}
	p := decodeShare(t, pod)
	if p["podcastGuid"] != "pg-1" || p["episodeGuid"] != nil || p["stationId"] != nil || p["imageUrl"] != nil {
		t.Errorf("podcast = %v", p)
	}
	// A podcast and an episode of the same feed are different items.
	ep := decodeShare(t, postShare(h, episodeBody(nil), ""))
	if ep["code"] == p["code"] {
		t.Error("episode and podcast of one feed share a code")
	}
}

// The same body as the Dart model test (share_models_test.dart).
func TestShareJSONShape(t *testing.T) {
	h := shareAPI(newShares())
	rec := postShare(h, `{"kind":"episode","feedUrl":"https://feeds.example.com/show.xml","episodeGuid":"ep-42","title":"The one about black holes","podcastTitle":"Space Talk","imageUrl":"https://cdn.example.com/cover.jpg"}`, "")
	m := decodeShare(t, rec)
	code := m["code"].(string)
	want := `{"code":"` + code + `","url":"https://share.example.test/` + code + `","kind":"episode","feedUrl":"https://feeds.example.com/show.xml","episodeGuid":"ep-42","podcastGuid":null,"stationId":null,"title":"The one about black holes","podcastTitle":"Space Talk","imageUrl":"https://cdn.example.com/cover.jpg","description":null,"durationSeconds":null}`
	if got := strings.TrimSpace(rec.Body.String()); got != want {
		t.Errorf("POST body:\n got %s\nwant %s", got, want)
	}
	get := do(h, "/v1/shares/"+code, "")
	if get.Code != 200 || get.Header().Get("Content-Type") != "application/json" || strings.TrimSpace(get.Body.String()) != want {
		t.Errorf("GET: %d %q\n got %s\nwant %s", get.Code, get.Header().Get("Content-Type"), get.Body, want)
	}
}

func TestShareCreateRejectsInvalidInput(t *testing.T) {
	long := func(n int) string { return strings.Repeat("a", n) }
	runes := func(n int) string { return strings.Repeat("é", n) }
	set := func(k string, v any) func(map[string]any) { return func(m map[string]any) { m[k] = v } }
	del := func(k string) func(map[string]any) { return func(m map[string]any) { delete(m, k) } }
	for _, tc := range []struct {
		name string
		mod  func(map[string]any)
	}{
		{"unknown kind", set("kind", "playlist")},
		{"empty kind", set("kind", "")},
		{"missing kind", del("kind")},
		{"missing title", del("title")},
		{"blank title", set("title", "   ")},
		{"title over 200 characters", set("title", runes(201))},
		{"title with a control character", set("title", "a\x07b")},
		{"title with NUL", set("title", "a\x00b")},
		{"podcastTitle over 200 characters", set("podcastTitle", runes(201))},
		{"description over 300 characters", set("description", runes(301))},
		{"description with a control character", set("description", "a\x1bb")},
		{"missing feedUrl", del("feedUrl")},
		{"feedUrl not a URL", set("feedUrl", "feeds.example.com/show.xml")},
		{"feedUrl ftp", set("feedUrl", "ftp://feeds.example.com/show.xml")},
		{"feedUrl javascript", set("feedUrl", "javascript:alert(1)")},
		{"feedUrl over 2048 bytes", set("feedUrl", "https://feeds.example.com/"+long(2048))},
		{"feedUrl with a space", set("feedUrl", "https://feeds.example.com/a b.xml")},
		{"missing episodeGuid", del("episodeGuid")},
		{"empty episodeGuid", set("episodeGuid", "")},
		{"episodeGuid over 1024 bytes", set("episodeGuid", long(1025))},
		{"imageUrl ftp", set("imageUrl", "ftp://cdn.example.com/c.jpg")},
		{"imageUrl with userinfo", set("imageUrl", "https://u:p@cdn.example.com/c.jpg")},
		{"imageUrl signed", set("imageUrl", "https://cdn.example.com/c.jpg?signature=abc")},
		{"imageUrl over 2048 bytes", set("imageUrl", "https://cdn.example.com/"+long(2048))},
		{"stationId on an episode", set("stationId", "curated:rne")},
		{"podcastGuid on an episode", set("podcastGuid", "pg")},
		{"episode title types", set("title", 5)},
	} {
		t.Run(tc.name, func(t *testing.T) {
			s := newShares()
			rec := postShare(shareAPI(s), episodeBody(tc.mod), "")
			if rec.Code != http.StatusBadRequest || errorCode(t, rec) != "invalid_request" {
				t.Fatalf("status = %d %s", rec.Code, rec.Body)
			}
			if n := s.upserts.Load(); n != 0 {
				t.Errorf("a rejected request reached the store %d times", n)
			}
			// The answer never echoes what was sent.
			if strings.Contains(rec.Body.String(), "feeds.example.com") || strings.Contains(rec.Body.String(), "abc") {
				t.Errorf("the error repeats the input: %s", rec.Body)
			}
		})
	}
}

// privateFeeds are feed URLs that belong to one listener (S7): credentials,
// a secret-looking query name, a path segment with a private word, or a host
// of a paid-feed service.
var privateFeeds = []string{
	"https://feeds.example.com/private/abc123/feed.xml",
	" https://feeds.example.com/private/abc123/feed.xml ", // checked after trimming, as stored
	"https://feeds.example.com/show/token-abc123.xml",
	"https://feeds.example.com/SECRET/abc.xml",
	"https://feeds.example.com/auth/abc.xml",
	"https://feeds.example.com/premium_feed/abc.xml",
	"https://feeds.example.com/members/abc.xml",
	"https://feeds.example.com/member/abc.xml",
	"https://feeds.example.com/subscriber/abc.xml",
	"https://feeds.example.com/subscribers/abc.xml",
	"https://feeds.example.com/patron/abc.xml",
	"https://feeds.example.com/patrons.xml",
	"https://feeds.example.com/%70rivate/abc.xml",
	"https://feeds.supercast.com/episodes/abc123.rss",
	"https://show.supercast.com/feeds/abc123",
	"https://www.patreon.com/rss/creator",
	"https://patreon.com/rss/creator",
	"https://feeds.memberful.com/abc.rss",
	"https://show.supportingcast.fm/content/abc.rss",
	"https://SHOW.Supercast.com./feeds/abc",
}

// credentialFeeds were refused before T11 and keep their invalid_request.
var credentialFeeds = []string{
	"https://user:pass@feeds.example.com/show.xml",
	"https://user@feeds.example.com/show.xml",
	"https://feeds.example.com/show.xml?token=abc",
	"https://feeds.example.com/show.xml?Token=abc",
	"https://feeds.example.com/show.xml?%74oken=abc",
	"https://b.s3.amazonaws.com/show.xml?X-Amz-Signature=abc&X-Amz-Expires=60",
	"https://feeds.example.com/show.xml?a=1&key=abc",
}

// An invalid URL stays an invalid request even when its path looks private:
// the private check runs on the validated feed only.
func TestSharePrivateCheckUsesTheValidatedFeed(t *testing.T) {
	invalid := append([]string{
		"ftp://feeds.example.org/private/rss",
		"https://feeds.example.org/private/some feed.xml",
		"http://127.0.0.1/token/rss",
		"https://user@feeds.example.org/private/rss",
	}, credentialFeeds...)
	for _, u := range invalid {
		s := newShares()
		r := postShare(shareAPI(s), episodeBody(func(m map[string]any) { m["feedUrl"] = u }), "")
		if r.Code != 400 || errorCode(t, r) != "invalid_request" || s.upserts.Load() != 0 {
			t.Errorf("%q: status=%d body=%s upserts=%d", u, r.Code, r.Body, s.upserts.Load())
		}
	}
}

// publicFeeds have long ids or lookalike words and stay shareable.
var publicFeeds = []string{
	"https://feeds.acast.com/public/shows/69779e4cf4b515342e3b249c",
	"https://anchor.fm/s/10e30d900/podcast/rss",
	"https://rss.libsyn.com/shows/89874/destinations/444979.xml",
	"https://feeds.ivoox.com/feed_fg_f142809_filtro_1.xml",
	"https://feeds.example.com/privateer/tokens/keyword/authors/premiums/membership.xml",
	"https://feeds.megaphone.fm/ABCD1234567890",
	"https://notsupercast.com/feed.xml",
	"https://supercast.com.example.org/feed.xml",
}

func TestShareCreateRefusesPrivateFeeds(t *testing.T) {
	for _, kind := range []string{"episode", "podcast"} {
		for _, u := range privateFeeds {
			s := newShares()
			body := episodeBody(func(m map[string]any) { m["feedUrl"] = u })
			if kind == "podcast" {
				b, _ := json.Marshal(map[string]string{"kind": "podcast", "feedUrl": u, "title": "T"})
				body = string(b)
			}
			rec := postShare(shareAPI(s), body, "")
			if rec.Code != http.StatusBadRequest || errorCode(t, rec) != "private_feed" {
				t.Errorf("%s %s: %d %s", kind, u, rec.Code, rec.Body)
			}
			if n := s.upserts.Load(); n != 0 {
				t.Errorf("%s %s: a refused request reached the store %d times", kind, u, n)
			}
			if strings.Contains(rec.Body.String(), "abc") {
				t.Errorf("%s %s: the error repeats the input: %s", kind, u, rec.Body)
			}
		}
	}
	for _, u := range publicFeeds {
		if rec := postShare(shareAPI(newShares()), episodeBody(func(m map[string]any) { m["feedUrl"] = u }), ""); rec.Code != http.StatusCreated {
			t.Errorf("%s: %d %s", u, rec.Code, rec.Body)
		}
	}
}

// A cover image is not a feed: a path word does not make it private, and a
// signed cover URL stays a plain invalid request.
func TestShareCreateCoverIsNotAFeed(t *testing.T) {
	h := shareAPI(newShares())
	if rec := postShare(h, episodeBody(func(m map[string]any) { m["imageUrl"] = "https://cdn.example.com/premium/members/cover.jpg" }), ""); rec.Code != http.StatusCreated {
		t.Errorf("path words: %d %s", rec.Code, rec.Body)
	}
	if rec := postShare(h, episodeBody(func(m map[string]any) { m["imageUrl"] = "https://cdn.example.com/c.jpg?signature=abc" }), ""); rec.Code != http.StatusBadRequest || errorCode(t, rec) != "invalid_request" {
		t.Errorf("signed cover: %d %s", rec.Code, rec.Body)
	}
}

func TestShareCreateAcceptsTheLimits(t *testing.T) {
	h := shareAPI(newShares())
	rec := postShare(h, episodeBody(func(m map[string]any) {
		m["title"], m["podcastTitle"] = strings.Repeat("é", 200), strings.Repeat("é", 200)
		m["description"] = strings.Repeat("é", 300)
		m["episodeGuid"] = strings.Repeat("g", 1024)
		m["feedUrl"] = "https://feeds.example.com/" + strings.Repeat("a", 2048-len("https://feeds.example.com/"))
		m["imageUrl"] = "https://cdn.example.com/" + strings.Repeat("a", 2048-len("https://cdn.example.com/"))
	}), "")
	if rec.Code != http.StatusCreated {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
}

func TestShareCreateRejectsKindSpecificMistakes(t *testing.T) {
	for name, body := range map[string]string{
		"podcast without feedUrl":      `{"kind":"podcast","title":"T"}`,
		"podcast with episodeGuid":     `{"kind":"podcast","feedUrl":"https://f.example.com/a.xml","episodeGuid":"x","title":"T"}`,
		"podcast with podcastTitle":    `{"kind":"podcast","feedUrl":"https://f.example.com/a.xml","podcastTitle":"x","title":"T"}`,
		"podcast with stationId":       `{"kind":"podcast","feedUrl":"https://f.example.com/a.xml","stationId":"curated:x","title":"T"}`,
		"radio without stationId":      `{"kind":"radio","title":"T"}`,
		"radio with feedUrl":           `{"kind":"radio","stationId":"curated:rne","feedUrl":"https://f.example.com/a.xml","title":"T"}`,
		"radio with episodeGuid":       `{"kind":"radio","stationId":"curated:rne","episodeGuid":"x","title":"T"}`,
		"radio upper-case uuid":        `{"kind":"radio","stationId":"960E57C5-0601-11E8-AE97-52543BE04C81","title":"T"}`,
		"radio malformed curated slug": `{"kind":"radio","stationId":"curated:Bad Slug","title":"T"}`,
		"radio stationId over 80":      `{"kind":"radio","stationId":"curated:` + strings.Repeat("a", 80) + `","title":"T"}`,
	} {
		t.Run(name, func(t *testing.T) {
			s := newShares()
			rec := postShare(shareAPI(s), body, "")
			if rec.Code != http.StatusBadRequest || s.upserts.Load() != 0 {
				t.Errorf("%d %s (store calls %d)", rec.Code, rec.Body, s.upserts.Load())
			}
		})
	}
}

func TestShareCreateRejectsBadBodies(t *testing.T) {
	for name, body := range map[string]string{
		"not json":    `kind=episode`,
		"an array":    `[]`,
		"two objects": episodeBody(nil) + episodeBody(nil),
		"empty":       ``,
		"over 8 KiB":  episodeBody(func(m map[string]any) { m["description"] = strings.Repeat("a", 9<<10) }),
	} {
		t.Run(name, func(t *testing.T) {
			s := newShares()
			rec := postShare(shareAPI(s), body, "")
			if rec.Code != http.StatusBadRequest || errorCode(t, rec) != "invalid_request" || s.upserts.Load() != 0 {
				t.Errorf("%d %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestShareGetUnknownOrMalformedCodeIs404(t *testing.T) {
	h := shareAPI(newShares())
	for _, code := range []string{"nosuchcode", "short", "UPPERCASE9", "waytoolongcode1", "a%2Fb", "k7m2q9xw.", "k7m2-9xwd"} {
		rec := do(h, "/v1/shares/"+code, "")
		if rec.Code != http.StatusNotFound || errorCode(t, rec) != "not_found" {
			t.Errorf("%s: %d %s", code, rec.Code, rec.Body)
		}
	}
}

func TestShareRoutesNeedTheAppToken(t *testing.T) {
	h := shareAPI(newShares(), httpapi.WithAppToken("tok"))
	if rec := postShare(h, episodeBody(nil), ""); rec.Code != http.StatusUnauthorized {
		t.Errorf("POST without token: %d", rec.Code)
	}
	if rec := do(h, "/v1/shares/nosuchcode", ""); rec.Code != http.StatusUnauthorized {
		t.Errorf("GET without token: %d", rec.Code)
	}
	req := httptest.NewRequest(http.MethodPost, "/v1/shares", strings.NewReader(episodeBody(nil)))
	req.Header.Set("X-App-Token", "tok")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Errorf("POST with the token and no account: %d %s", rec.Code, rec.Body)
	}
}

func TestShareUnavailableWithoutStoreOrHost(t *testing.T) {
	for name, h := range map[string]http.Handler{
		"no store": httpapi.NewHandler(httpapi.WithShareHost(shareHost)),
		"no host":  httpapi.NewHandler(httpapi.WithShares(newShares())),
	} {
		for _, rec := range []*httptest.ResponseRecorder{postShare(h, episodeBody(nil), ""), do(h, "/v1/shares/nosuchcode", "")} {
			if rec.Code != http.StatusServiceUnavailable || errorCode(t, rec) != "shares_unavailable" {
				t.Errorf("%s: %d %s", name, rec.Code, rec.Body)
			}
		}
	}
}

func TestShareCreateRateLimitPerIP(t *testing.T) {
	clock := &testClock{t: t0}
	h := shareAPI(newShares(), httpapi.WithClock(clock.now),
		httpapi.WithShareLimits(httpapi.ShareLimits{Create: 2, CreateWindow: time.Hour, View: 1000, ViewWindow: time.Minute}))
	n := 0
	body := func() string {
		n++
		return episodeBody(func(m map[string]any) { m["episodeGuid"] = "g" + string(rune('a'+n)) })
	}
	for i := 0; i < 2; i++ {
		if rec := postShare(h, body(), "192.0.2.1:1000"); rec.Code != http.StatusCreated {
			t.Fatalf("request %d: %d", i, rec.Code)
		}
	}
	rec := postShare(h, body(), "192.0.2.1:1000")
	if rec.Code != http.StatusTooManyRequests || errorCode(t, rec) != "rate_limited" || rec.Header().Get("Retry-After") == "" {
		t.Fatalf("third: %d %q %s", rec.Code, rec.Header().Get("Retry-After"), rec.Body)
	}
	if rec := postShare(h, body(), "192.0.2.2:1000"); rec.Code != http.StatusCreated {
		t.Errorf("another IP: %d", rec.Code)
	}
	// Reading a record does not spend the creation budget.
	if rec := do(h, "/v1/shares/nosuchcode", "192.0.2.1:1000"); rec.Code != http.StatusNotFound {
		t.Errorf("GET from the limited IP: %d", rec.Code)
	}
	clock.advance(time.Hour)
	if rec := postShare(h, body(), "192.0.2.1:1000"); rec.Code != http.StatusCreated {
		t.Errorf("after the window: %d", rec.Code)
	}
}

func TestShareRejectedRequestsStillCountForTheLimit(t *testing.T) {
	h := shareAPI(newShares(), httpapi.WithShareLimits(httpapi.ShareLimits{Create: 2, CreateWindow: time.Hour, View: 1000, ViewWindow: time.Minute}))
	for i := 0; i < 2; i++ {
		postShare(h, `{}`, "192.0.2.1:1000")
	}
	if rec := postShare(h, episodeBody(nil), "192.0.2.1:1000"); rec.Code != http.StatusTooManyRequests {
		t.Errorf("after two invalid requests: %d", rec.Code)
	}
}

func TestShareGetRateLimitPerIP(t *testing.T) {
	h := shareAPI(newShares(), httpapi.WithRateLimit(2, time.Minute))
	for i := 0; i < 2; i++ {
		do(h, "/v1/shares/nosuchcode", "192.0.2.1:1000")
	}
	rec := do(h, "/v1/shares/nosuchcode", "192.0.2.1:1000")
	if rec.Code != http.StatusTooManyRequests || errorCode(t, rec) != "rate_limited" || rec.Header().Get("Retry-After") == "" {
		t.Errorf("%d %s", rec.Code, rec.Body)
	}
}

func TestShareCodeCollisionProposesAnotherCode(t *testing.T) {
	s := newShares()
	s.taken.Store(2)
	rec := postShare(shareAPI(s), episodeBody(nil), "")
	if rec.Code != http.StatusCreated {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	if len(s.proposals) != 3 || s.proposals[0] == s.proposals[1] || s.proposals[1] == s.proposals[2] {
		t.Errorf("proposals = %v, want three different codes", s.proposals)
	}
	for _, c := range s.proposals {
		if !codeRE.MatchString(c) {
			t.Errorf("proposed code %q", c)
		}
	}
	if decodeShare(t, rec)["code"] != s.proposals[2] {
		t.Error("the answer does not carry the code that was stored")
	}

	always := newShares()
	always.taken.Store(1000)
	if rec := postShare(shareAPI(always), episodeBody(nil), ""); rec.Code != http.StatusInternalServerError || errorCode(t, rec) != "internal_error" {
		t.Errorf("endless collisions: %d %s", rec.Code, rec.Body)
	}
	if n := always.upserts.Load(); n > 10 {
		t.Errorf("tried %d codes, want a small bound", n)
	}
}

func TestShareCodesDifferBetweenItems(t *testing.T) {
	h := shareAPI(newShares())
	seen := map[string]bool{}
	for i := 0; i < 200; i++ {
		c := decodeShare(t, postShare(h, episodeBody(func(m map[string]any) { m["episodeGuid"] = "e" + strings.Repeat("x", i) }), ""))["code"].(string)
		if seen[c] || !codeRE.MatchString(c) {
			t.Fatalf("code %q repeated or malformed", c)
		}
		seen[c] = true
	}
}

func TestShareStoreFailureIsAFixed500AndNothingIsLogged(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logs, nil))
	s := newShares()
	s.err = errors.New("pq: connection to host 10.0.0.5 failed for https://feeds.example.com/show.xml")
	h := shareAPI(s, httpapi.WithLogger(logger))
	rec := postShare(h, episodeBody(nil), "")
	if rec.Code != http.StatusInternalServerError || errorCode(t, rec) != "internal_error" || strings.Contains(rec.Body.String(), "10.0.0.5") {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	s.err = nil
	good := decodeShare(t, postShare(h, episodeBody(nil), ""))
	s.ShareStore.(*storetest.Fake).FailNext(errors.New("boom 10.0.0.5"))
	rec = do(h, "/v1/shares/"+good["code"].(string), "")
	if rec.Code != http.StatusInternalServerError || errorCode(t, rec) != "internal_error" {
		t.Errorf("GET failure: %d %s", rec.Code, rec.Body)
	}
	for _, leak := range []string{"10.0.0.5", "feeds.example.com", "black holes", good["code"].(string)} {
		if strings.Contains(logs.String(), leak) {
			t.Errorf("log leaks %q: %s", leak, logs.String())
		}
	}
	if logs.Len() == 0 {
		t.Error("a store failure should leave a fixed log line")
	}
}

func TestShareSuccessLogsNothing(t *testing.T) {
	var logs bytes.Buffer
	h := shareAPI(newShares(), httpapi.WithLogger(slog.New(slog.NewJSONHandler(&logs, nil))))
	c := decodeShare(t, postShare(h, episodeBody(nil), "198.51.100.7:4000"))["code"].(string)
	do(h, "/v1/shares/"+c, "198.51.100.7:4000")
	do(h, "/v1/shares/nosuchcode", "198.51.100.7:4000")
	if logs.Len() != 0 {
		t.Errorf("log lines for normal requests: %s", logs.String())
	}
}

func TestShareCreateRejectsNonPublicURLs(t *testing.T) {
	hosts := []string{
		"http://localhost/feed.xml", "http://LOCALHOST:8080/f", "http://localhost./f", "http://10.0.0.5/f.xml", "http://172.16.0.1/f", "http://192.168.1.1/f",
		"http://127.0.0.1/f", "http://127.1/f", "http://[::1]/f", "http://[fe80::1]/f", "http://[fd00::1]/f", "http://[::ffff:10.0.0.1]/f",
		"http://169.254.169.254/latest/meta-data", "http://100.64.0.1/f", "http://0.0.0.0/f", "http://2130706433/f", "http://0x7f.0.0.1/f",
		"http://printer.local/f", "http://nas/f", "http://intranet/feed", "http://host.internal/f", "http://db.lan/f", "http://a.localhost/f",
		"http://1.2.3.4.5/f", "https://example.invalid/f",
	}
	for _, field := range []string{"feedUrl", "imageUrl"} {
		for _, u := range hosts {
			s := newShares()
			rec := postShare(shareAPI(s), episodeBody(func(m map[string]any) { m[field] = u }), "")
			if rec.Code != http.StatusBadRequest || errorCode(t, rec) != "invalid_request" || s.upserts.Load() != 0 {
				t.Errorf("%s %s: %d (store calls %d)", field, u, rec.Code, s.upserts.Load())
			}
		}
	}
	for _, u := range []string{"https://feeds.example.com/a.xml", "http://93.184.216.34/f", "http://[2606:4700:4700::1111]/f", "https://xn--bcher-kva.example/f", "https://a.b.c.example.co.uk:8443/f", "https://feeds.example.test/show.xml"} {
		if rec := postShare(shareAPI(newShares()), episodeBody(func(m map[string]any) { m["feedUrl"] = u }), ""); rec.Code != http.StatusCreated {
			t.Errorf("%s: %d %s", u, rec.Code, rec.Body)
		}
	}
}

func TestShareCreateRejectsUnknownFieldsAndTrailingValues(t *testing.T) {
	for name, body := range map[string]string{
		"unknown field":   episodeBody(func(m map[string]any) { m["userId"] = "u1" }),
		"misspelled key":  episodeBody(func(m map[string]any) { m["feedURL"] = "https://f.example.com/x" }),
		"trailing value":  episodeBody(nil) + ` {}`,
		"trailing garble": episodeBody(nil) + `x`,
	} {
		t.Run(name, func(t *testing.T) {
			s := newShares()
			rec := postShare(shareAPI(s), body, "")
			if rec.Code != http.StatusBadRequest || errorCode(t, rec) != "invalid_request" || s.upserts.Load() != 0 {
				t.Errorf("%d %s (store calls %d)", rec.Code, rec.Body, s.upserts.Load())
			}
		})
	}
}

func TestSharePodcastGuidLimitIs200BytesAndMatchesTheContract(t *testing.T) {
	h := shareAPI(newShares())
	body := func(n int) string {
		return `{"kind":"podcast","feedUrl":"https://f.example.com/a.xml","title":"T","podcastGuid":"` + strings.Repeat("g", n) + `"}`
	}
	if rec := postShare(h, body(200), ""); rec.Code != http.StatusCreated {
		t.Errorf("200 bytes: %d %s", rec.Code, rec.Body)
	}
	if rec := postShare(h, body(201), ""); rec.Code != http.StatusBadRequest {
		t.Errorf("201 bytes: %d", rec.Code)
	}
	raw, err := os.ReadFile("../../api/openapi.yaml")
	if err != nil {
		t.Fatal(err)
	}
	schema := string(raw)
	schema = schema[strings.Index(schema, "    CreateShareRequest:"):]
	schema = schema[:strings.Index(schema, "    Share:")]
	want := map[string]string{"feedUrl": "2048", "episodeGuid": "1024", "podcastGuid": "200", "stationId": "80", "title": "200", "podcastTitle": "200", "imageUrl": "2048", "description": "300"}
	for field, n := range want {
		block := schema[strings.Index(schema, "        "+field+":\n"):]
		m := regexp.MustCompile(`maxLength: (\d+)`).FindStringSubmatch(block)
		if m == nil || m[1] != n {
			t.Errorf("openapi maxLength of %s = %v, the server enforces %s", field, m, n)
		}
	}
}

func TestShareCreationsAreCountedForTheReport(t *testing.T) {
	stats := errsummary.New(time.Now)
	h := shareAPI(newShares(), httpapi.WithStats(stats))

	if rec := postShare(h, episodeBody(nil), ""); rec.Code != http.StatusCreated {
		t.Fatalf("first: %d", rec.Code)
	}
	if rec := postShare(h, episodeBody(func(m map[string]any) { m["title"] = "Again" }), ""); rec.Code != http.StatusOK {
		t.Fatalf("repeat: %d", rec.Code)
	}
	if rec := postShare(h, episodeBody(func(m map[string]any) { m["kind"] = "nope" }), ""); rec.Code != http.StatusBadRequest {
		t.Fatalf("rejected: %d", rec.Code)
	}
	if got := stats.SnapshotAndReset().SharesCreated; got != 1 {
		t.Errorf("SharesCreated = %d, want 1 (201 only)", got)
	}

	failing := newShares()
	failing.err = errors.New("boom")
	h = shareAPI(failing, httpapi.WithStats(stats))
	if rec := postShare(h, episodeBody(nil), ""); rec.Code != http.StatusInternalServerError {
		t.Fatalf("store failure: %d", rec.Code)
	}
	if got := stats.SnapshotAndReset().SharesCreated; got != 0 {
		t.Errorf("SharesCreated = %d after a 500, want 0", got)
	}
}

// The public read of a code is on the share host only (T7).
func TestShareAPIHostDoesNotServeDotJSON(t *testing.T) {
	h := shareAPI(newShares())
	rec := postShare(h, episodeBody(nil), "")
	code := decodeShare(t, rec)["code"].(string)
	for _, target := range []string{"/" + code + ".json", "/v1/shares/" + code + ".json"} {
		if r := do(h, target, ""); r.Code != http.StatusNotFound {
			t.Errorf("%s on the API host: %d %s", target, r.Code, r.Body)
		}
	}
}

func TestShareDurationSecondsRoundTripsAndRefreshes(t *testing.T) {
	h := shareAPI(newShares())
	first := postShare(h, episodeBody(func(m map[string]any) { m["durationSeconds"] = 3504 }), "")
	if first.Code != http.StatusCreated {
		t.Fatalf("%d %s", first.Code, first.Body)
	}
	a := decodeShare(t, first)
	code := a["code"].(string)
	if a["durationSeconds"] != float64(3504) {
		t.Errorf("POST durationSeconds = %v", a["durationSeconds"])
	}
	if got := decodeShare(t, do(h, "/v1/shares/"+code, "")); got["durationSeconds"] != float64(3504) {
		t.Errorf("GET durationSeconds = %v", got["durationSeconds"])
	}
	again := decodeShare(t, postShare(h, episodeBody(func(m map[string]any) { m["durationSeconds"] = 3600 }), ""))
	if again["code"] != code || again["durationSeconds"] != float64(3600) {
		t.Errorf("repeat with a duration = %v", again)
	}
	kept := decodeShare(t, postShare(h, episodeBody(nil), ""))
	if kept["code"] != code || kept["durationSeconds"] != float64(3600) {
		t.Errorf("repeat without a duration must keep it: %v", kept)
	}
	nul := decodeShare(t, postShare(h, episodeBody(func(m map[string]any) { m["durationSeconds"] = nil }), ""))
	if nul["durationSeconds"] != float64(3600) {
		t.Errorf("repeat with null must keep it: %v", nul)
	}
	pod := decodeShare(t, postShare(h, `{"kind":"podcast","feedUrl":"https://feeds.example.com/p.xml","title":"P"}`, ""))
	if v, ok := pod["durationSeconds"]; !ok || v != nil {
		t.Errorf("a podcast has a null durationSeconds: %v", pod)
	}
}

func TestShareDurationSecondsLimits(t *testing.T) {
	for _, ok := range []any{1, 172800, nil} {
		if rec := postShare(shareAPI(newShares()), episodeBody(func(m map[string]any) { m["durationSeconds"] = ok }), ""); rec.Code != http.StatusCreated {
			t.Errorf("durationSeconds %v: %d %s", ok, rec.Code, rec.Body)
		}
	}
	for name, v := range map[string]any{"zero": 0, "negative": -5, "over two days": 172801, "fraction": 1.5, "string": "60", "huge": 1e12} {
		t.Run(name, func(t *testing.T) {
			s := newShares()
			rec := postShare(shareAPI(s), episodeBody(func(m map[string]any) { m["durationSeconds"] = v }), "")
			if rec.Code != http.StatusBadRequest || s.upserts.Load() != 0 {
				t.Errorf("%d %s (store calls %d)", rec.Code, rec.Body, s.upserts.Load())
			}
		})
	}
	for name, body := range map[string]string{
		"podcast": `{"kind":"podcast","feedUrl":"https://f.example.com/a.xml","title":"T","durationSeconds":60}`,
		"radio":   `{"kind":"radio","stationId":"curated:rne","title":"T","durationSeconds":60}`,
	} {
		t.Run(name+" refuses a duration", func(t *testing.T) {
			s := newShares()
			rec := postShare(shareAPI(s), body, "")
			if rec.Code != http.StatusBadRequest || s.upserts.Load() != 0 || !strings.Contains(rec.Body.String(), "durationSeconds does not apply to a "+name) {
				t.Errorf("%d %s (store calls %d)", rec.Code, rec.Body, s.upserts.Load())
			}
		})
	}
}

// A repeated field name would be dropped silently by map decoding and the last
// value would win: refused, with nothing written.
func TestShareCreateRejectsDuplicateFieldNames(t *testing.T) {
	const feed = `"kind":"episode","feedUrl":"https://feeds.example.com/show.xml","episodeGuid":"ep-42"`
	for name, body := range map[string]string{
		"durationSeconds":        `{` + feed + `,"title":"T","durationSeconds":0,"durationSeconds":30}`,
		"title":                  `{` + feed + `,"title":"A","title":"B"}`,
		"kind":                   `{"kind":"podcast",` + feed + `,"title":"T"}`,
		"null then value":        `{` + feed + `,"title":"T","description":null,"description":"x"}`,
		"case variant":           `{` + feed + `,"title":"T","Title":"B"}`,
		"escaped name duplicate": `{` + feed + `,"title":"T","tit\u006ce":"B"}`,
		"object value":           `{` + feed + `,"title":"T","title":{"a":1}}`,
	} {
		t.Run(name, func(t *testing.T) {
			s := newShares()
			rec := postShare(shareAPI(s), body, "")
			if rec.Code != http.StatusBadRequest || s.upserts.Load() != 0 {
				t.Errorf("%d %s (store calls %d)", rec.Code, rec.Body, s.upserts.Load())
			}
		})
	}
	// The same names once each stay valid.
	if rec := postShare(shareAPI(newShares()), episodeBody(nil), ""); rec.Code != http.StatusCreated {
		t.Errorf("valid body: %d %s", rec.Code, rec.Body)
	}
}

func TestShareGetTakenDownIs410ShareRemoved(t *testing.T) {
	st := storetest.NewFake()
	h := shareAPI(st)
	rec := postShare(h, episodeBody(nil), "")
	if rec.Code != http.StatusCreated {
		t.Fatalf("create: %d %s", rec.Code, rec.Body)
	}
	first := decodeShare(t, rec)["code"].(string)
	if err := st.TakeDownShare(context.Background(), first, time.Now()); err != nil {
		t.Fatal(err)
	}
	rec = do(h, "/v1/shares/"+first, "")
	if rec.Code != http.StatusGone || errorCode(t, rec) != "share_removed" || rec.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("get: %d %s", rec.Code, rec.Body)
	}
	// Sharing the same item again gives a new code that works.
	rec = postShare(h, episodeBody(nil), "")
	second, _ := decodeShare(t, rec)["code"].(string)
	if rec.Code != http.StatusCreated || second == "" || second == first {
		t.Fatalf("re-share: %d %s (first %s)", rec.Code, rec.Body, first)
	}
	if rec := do(h, "/v1/shares/"+second, ""); rec.Code != http.StatusOK {
		t.Errorf("get new code: %d", rec.Code)
	}
}

// ---- the global daily cap (S5 of odd/tasks/launch-fixes.md) ----

func capSite(t *testing.T, limit int, opts ...httpapi.Option) (http.Handler, *recShares, *errsummary.Counters) {
	t.Helper()
	s := newShares()
	if err := s.SetShareDailyCap(context.Background(), limit, time.Now()); err != nil {
		t.Fatal(err)
	}
	stats := errsummary.New(time.Now)
	return shareAPI(s, append([]httpapi.Option{httpapi.WithStats(stats)}, opts...)...), s, stats
}

func radioBody(id string) string {
	return `{"kind":"radio","stationId":"curated:` + id + `","title":"Station ` + id + `"}`
}

func TestShareCapRefusesANewItemWith429AndItsOwnCode(t *testing.T) {
	clock := &testClock{t: time.Date(2026, 12, 22, 22, 30, 0, 0, time.UTC)}
	h, s, stats := capSite(t, 2, httpapi.WithClock(clock.now))
	for _, id := range []string{"a", "b"} {
		if rec := postShare(h, radioBody(id), ""); rec.Code != http.StatusCreated {
			t.Fatalf("%s under the cap: %d %s", id, rec.Code, rec.Body)
		}
	}
	rec := postShare(h, radioBody("c"), "")
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("at the cap: %d %s", rec.Code, rec.Body)
	}
	var body struct {
		Error struct{ Code, Message string }
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil || body.Error.Code != "share_cap_reached" || body.Error.Message == "" {
		t.Errorf("body = %s (%v)", rec.Body, err)
	}
	if got := rec.Header().Get("Retry-After"); got != "5400" { // 22:30 to midnight UTC
		t.Errorf("Retry-After = %q, want 5400", got)
	}
	if got := rec.Header().Get("Cache-Control"); !strings.Contains(got, "no-store") {
		t.Errorf("Cache-Control = %q", got)
	}
	if n, _ := s.CountShares(context.Background()); n != 2 {
		t.Errorf("stored = %d, want 2", n)
	}
	snap := stats.SnapshotAndReset()
	if snap.SharesRefused != 1 || snap.SharesCreated != 2 {
		t.Errorf("counters: refused=%d created=%d, want 1 and 2", snap.SharesRefused, snap.SharesCreated)
	}
	if len(snap.StoreErrors) != 0 {
		t.Errorf("a refusal is not a store error: %v", snap.StoreErrors)
	}
	// Midnight UTC: the new day has room again.
	clock.t = time.Date(2026, 12, 23, 0, 0, 0, 0, time.UTC)
	if rec := postShare(h, radioBody("c"), ""); rec.Code != http.StatusCreated {
		t.Errorf("next UTC day: %d %s", rec.Code, rec.Body)
	}
}

func TestShareCapStillAnswersAnItemThatHasACode(t *testing.T) {
	h, _, stats := capSite(t, 1)
	first := postShare(h, radioBody("a"), "")
	if first.Code != http.StatusCreated {
		t.Fatalf("first: %d", first.Code)
	}
	again := postShare(h, radioBody("a"), "")
	if again.Code != http.StatusOK || again.Body.String() != first.Body.String() {
		t.Errorf("same item at the cap: %d %s", again.Code, again.Body)
	}
	if rec := postShare(h, radioBody("b"), ""); rec.Code != http.StatusTooManyRequests {
		t.Errorf("new item at the cap: %d", rec.Code)
	}
	if got := stats.SnapshotAndReset().SharesRefused; got != 1 {
		t.Errorf("refused = %d, want 1 (the repeat is not refused)", got)
	}
}

func TestShareCapOutranksNothingBeforeTheClientRateLimit(t *testing.T) {
	h, _, _ := capSite(t, 1, httpapi.WithShareLimits(httpapi.ShareLimits{Create: 1, CreateWindow: time.Hour, View: 10, ViewWindow: time.Minute}))
	if rec := postShare(h, radioBody("a"), "198.51.100.7:1"); rec.Code != http.StatusCreated {
		t.Fatal(rec.Code)
	}
	rec := postShare(h, radioBody("b"), "198.51.100.7:1") // over the per-IP budget and over the cap
	if rec.Code != http.StatusTooManyRequests || !strings.Contains(rec.Body.String(), `"rate_limited"`) {
		t.Errorf("the per-IP limiter must answer first: %d %s", rec.Code, rec.Body)
	}
}

func TestShareCapIsNotAppliedToInvalidRequests(t *testing.T) {
	h, _, stats := capSite(t, 1)
	postShare(h, radioBody("a"), "")
	if rec := postShare(h, `{"kind":"radio"}`, ""); rec.Code != http.StatusBadRequest {
		t.Errorf("invalid body at the cap: %d, want 400", rec.Code)
	}
	if got := stats.SnapshotAndReset().SharesRefused; got != 0 {
		t.Errorf("refused = %d, want 0", got)
	}
}

func TestShareCapKeepsTheCodeRetryLoop(t *testing.T) {
	h, s, _ := capSite(t, 5)
	s.taken.Store(2)
	if rec := postShare(h, radioBody("a"), ""); rec.Code != http.StatusCreated {
		t.Errorf("taken codes below the cap: %d %s", rec.Code, rec.Body)
	}
}

// midnightShares moves the clock across UTC midnight right after the store
// evaluated a capped creation, as a slow store call would.
type midnightShares struct {
	*recShares
	clock *testClock
	to    time.Time
}

func (m *midnightShares) UpsertShareCapped(ctx context.Context, s store.Share, now time.Time) (store.Share, bool, error) {
	out, created, err := m.recShares.UpsertShareCapped(ctx, s, now)
	m.clock.mu.Lock()
	m.clock.t = m.to
	m.clock.mu.Unlock()
	return out, created, err
}

// The request is one instant: a refusal the store gave 100 ms before midnight
// waits one second, not a day, even if the clock passes midnight meanwhile.
func TestShareCapRetryAfterUsesTheInstantTheStoreUsed(t *testing.T) {
	clock := &testClock{t: time.Date(2026, 12, 22, 23, 59, 59, 900_000_000, time.UTC)}
	rs := newShares()
	if err := rs.SetShareDailyCap(context.Background(), 1, clock.t); err != nil {
		t.Fatal(err)
	}
	h := shareAPI(&midnightShares{recShares: rs, clock: clock, to: time.Date(2026, 12, 23, 0, 0, 0, 100_000_000, time.UTC)}, httpapi.WithClock(clock.now))
	if rec := postShare(h, radioBody("a"), ""); rec.Code != http.StatusCreated {
		t.Fatalf("first: %d %s", rec.Code, rec.Body)
	}
	clock.t = time.Date(2026, 12, 22, 23, 59, 59, 900_000_000, time.UTC)
	rec := postShare(h, radioBody("b"), "")
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("refusal: %d %s", rec.Code, rec.Body)
	}
	if got := rec.Header().Get("Retry-After"); got != "1" {
		t.Errorf("Retry-After = %q, want 1", got)
	}
}
