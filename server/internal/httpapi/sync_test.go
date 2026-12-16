package httpapi_test

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
)

type syncItem = map[string]any

type syncResp struct {
	Cursor     string `json:"cursor"`
	ServerTime int64  `json:"server_time"`
	More       bool   `json:"more"`
	Changes    struct {
		Subscriptions []map[string]any `json:"subscriptions"`
		EpisodeStates []map[string]any `json:"episode_states"`
		Queue         map[string]any   `json:"queue"`
		Settings      []map[string]any `json:"settings"`

		PodcastSettings []map[string]any `json:"podcast_settings"`
		History         []map[string]any `json:"history"`
		ListeningStats  []map[string]any `json:"listening_stats"`
		EpisodeArchive  []map[string]any `json:"episode_archive"`
		SmartList       []map[string]any `json:"smart_list"`
		Bookmark        []map[string]any `json:"bookmark"`
		Folder          []map[string]any `json:"folder"`
		PodcastFolder   []map[string]any `json:"podcast_folder"`
		EpisodeSort     []map[string]any `json:"episode_sort"`
		RadioFavourite  []map[string]any `json:"radio_favourite"`

		GeneratedTranscript []map[string]any `json:"generated_transcript"`
	} `json:"changes"`
}

var nowMS = t0.UnixMilli()

func (e *env) syncCall(tok string, body any) *httptest.ResponseRecorder {
	e.t.Helper()
	return e.call("POST", "/v1/sync", body, bearer(tok))
}

func (e *env) syncOK(tok string, body any) syncResp {
	e.t.Helper()
	rec := e.syncCall(tok, body)
	if rec.Code != 200 {
		e.t.Fatalf("sync = %d %s", rec.Code, rec.Body)
	}
	return decode[syncResp](e.t, rec)
}

func sub(url, title string, at int64, dev string) syncItem {
	return syncItem{"feed_url": url, "title": title, "added_at": 1, "removed": false, "updated_at": at, "device_id": dev}
}

func ep(url, guid string, pos int64, at int64, dev string) syncItem {
	return syncItem{"feed_url": url, "guid": guid, "position_ms": pos, "played": false, "played_at": nil, "updated_at": at, "device_id": dev}
}

func setting(key string, value any, at int64, dev string) syncItem {
	return syncItem{"key": key, "value": value, "updated_at": at, "device_id": dev}
}

func changes(k string, items ...syncItem) map[string]any { return map[string]any{k: items} }

// req builds a request; a nil ch omits "changes" (an explicit null is refused).
func req(cursor any, ch map[string]any) map[string]any {
	r := map[string]any{"cursor": cursor}
	if ch != nil {
		r["changes"] = ch
	}
	return r
}

const feed = "https://feeds.example.com/show"

// ---- access ----

func TestSyncNeedsABearerToken(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	body := req(nil, nil)
	for name, hdr := range map[string]map[string]string{
		"no header":    nil,
		"wrong token":  bearer("nope"),
		"basic scheme": {"Authorization": "Basic " + tok},
		"token only":   {"Authorization": tok},
		"empty bearer": {"Authorization": "Bearer "},
	} {
		t.Run(name, func(t *testing.T) { e.wantError(e.call("POST", "/v1/sync", body, hdr), 401, "unauthorized") })
	}
	if rec := e.call("POST", "/v1/sync", body, map[string]string{"Authorization": "bearer " + tok}); rec.Code != 200 {
		t.Errorf("lower-case scheme = %d, want 200", rec.Code)
	}
	if rec := e.call("GET", "/v1/sync", nil, bearer(tok)); rec.Code != 405 {
		t.Errorf("GET = %d, want 405", rec.Code)
	}
}

func TestSyncNeedsTheAppTokenToo(t *testing.T) {
	e := newEnv(t, httpapi.WithAppToken("app-secret"))
	app := map[string]string{"X-App-Token": "app-secret"}
	if rec := e.call("POST", "/v1/auth/code", map[string]string{"email": "a@example.com"}, app); rec.Code != 202 {
		t.Fatalf("code request = %d %s", rec.Code, rec.Body)
	}
	rec := e.call("POST", "/v1/auth/token", map[string]string{"email": "a@example.com", "code": e.mail.lastCode(t)}, app)
	if rec.Code != 200 {
		t.Fatalf("sign in = %d %s", rec.Code, rec.Body)
	}
	access := decode[tokenResp](t, rec).AccessToken
	rec = e.call("POST", "/v1/sync", req(nil, nil), bearer(access))
	e.wantError(rec, 401, "unauthorized")
	if !strings.Contains(rec.Body.String(), "app token") {
		t.Errorf("message = %s, want the app token message", rec.Body)
	}
	both := bearer(access)
	both["X-App-Token"] = "app-secret"
	if rec := e.call("POST", "/v1/sync", req(nil, nil), both); rec.Code != 200 {
		t.Errorf("with both tokens = %d %s", rec.Code, rec.Body)
	}
}

func TestSyncWithoutADatabaseIs503(t *testing.T) {
	h := httpapi.NewHandler()
	rec := httptest.NewRecorder()
	r := httptest.NewRequest("POST", "/v1/sync", strings.NewReader("{}"))
	r.Header.Set("Authorization", "Bearer x")
	h.ServeHTTP(rec, r)
	if rec.Code != 503 || !strings.Contains(rec.Body.String(), "accounts_unavailable") {
		t.Errorf("= %d %s", rec.Code, rec.Body)
	}
}

func TestSyncAfterAccountDeletionIs401(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("subscriptions", sub(feed, "t", nowMS, "d"))))
	if rec := e.call("DELETE", "/v1/account", nil, bearer(tok)); rec.Code != 204 {
		t.Fatal(rec.Code)
	}
	e.wantError(e.syncCall(tok, req(nil, nil)), 401, "unauthorized")
	// The same address starts with nothing.
	tok2 := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok2, req(nil, nil))
	if r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 {
		t.Errorf("re-created account: %+v", r)
	}
}

func TestSyncUnknownUserIs401(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	// The access token resolves, then the store says the user is gone.
	e.st.FailAfter(1, store.ErrNotFound)
	e.wantError(e.syncCall(tok, req(nil, nil)), 401, "unauthorized")
}

// ---- shape ----

func TestSyncEmptyResponseShape(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	for name, body := range map[string]any{
		"null cursor, no changes": req(nil, nil),
		"empty object":            map[string]any{},
		"empty changes":           map[string]any{"cursor": nil, "changes": map[string]any{}},
		"explicit nulls":          map[string]any{"cursor": nil, "changes": map[string]any{"queue": nil}},
	} {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, body)
			want := fmt.Sprintf(`{"cursor":"0","server_time":%d,"more":false,"capabilities":["episode_sort","radio_favourite","last_station"],"changes":{"subscriptions":[],"episode_states":[],"queue":null,"settings":[],"podcast_settings":[],"history":[],"listening_stats":[],"episode_archive":[],"smart_list":[],"bookmark":[],"folder":[],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`+"\n", nowMS)
			if rec.Code != 200 || rec.Body.String() != want {
				t.Errorf("= %d %q\nwant %q", rec.Code, rec.Body, want)
			}
			if got := rec.Header().Get("Cache-Control"); got != "no-store" {
				t.Errorf("Cache-Control = %q", got)
			}
			if got := rec.Header().Get("Content-Type"); got != "application/json" {
				t.Errorf("Content-Type = %q", got)
			}
		})
	}
}

func TestSyncRoundTripsEveryKind(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	played := nowMS - 1000
	body := req(nil, map[string]any{
		"subscriptions": []syncItem{
			{"feed_url": feed, "title": "Show", "added_at": 5, "removed": true, "updated_at": nowMS, "device_id": "phone"},
		},
		"episode_states": []syncItem{
			{"feed_url": feed, "guid": "ep 1", "position_ms": 61000, "played": true, "played_at": played, "updated_at": nowMS, "device_id": "phone"},
			ep(feed, "ep2", 0, nowMS, "phone"),
		},
		"queue": syncItem{"items": []syncItem{{"feed_url": feed, "guid": "ep2"}, {"feed_url": feed, "guid": "ep 1"}}, "updated_at": nowMS, "device_id": "phone"},
		"settings": []syncItem{
			setting("playback_speed", 1.25, nowMS, "phone"),
			setting("skip_back_seconds", 15, nowMS, "phone"),
			setting("skip_forward_seconds", 30, nowMS, "phone"),
			setting("autoplay_queue", true, nowMS, "phone"),
			setting("headset_buttons", "episode", nowMS, "phone"),
		},
	})
	r := e.syncOK(tok, body)
	if r.Cursor != "9" || r.More || r.ServerTime != nowMS {
		t.Fatalf("cursor %q more %v server_time %d", r.Cursor, r.More, r.ServerTime)
	}
	if got := r.Changes.Subscriptions; len(got) != 1 || got[0]["title"] != "Show" || got[0]["removed"] != true || got[0]["added_at"] != float64(5) || got[0]["device_id"] != "phone" || got[0]["updated_at"] != float64(nowMS) {
		t.Errorf("subscriptions = %v", got)
	}
	if got := r.Changes.EpisodeStates; len(got) != 2 || got[0]["guid"] != "ep 1" || got[0]["position_ms"] != float64(61000) || got[0]["played"] != true || got[0]["played_at"] != float64(played) || got[1]["played_at"] != nil {
		t.Errorf("episode states = %v", got)
	}
	if _, has := r.Changes.EpisodeStates[1]["played_at"]; !has {
		t.Errorf("played_at missing from an unplayed episode: %v", r.Changes.EpisodeStates[1])
	}
	q := r.Changes.Queue
	items, _ := q["items"].([]any)
	if len(items) != 2 || items[0].(map[string]any)["guid"] != "ep2" || q["device_id"] != "phone" {
		t.Errorf("queue = %v", q)
	}
	vals := map[string]any{}
	for _, s := range r.Changes.Settings {
		vals[s["key"].(string)] = s["value"]
	}
	want := map[string]any{"playback_speed": 1.25, "skip_back_seconds": float64(15), "skip_forward_seconds": float64(30), "autoplay_queue": true, "headset_buttons": "episode"}
	if fmt.Sprint(vals) != fmt.Sprint(want) {
		t.Errorf("settings = %v, want %v", vals, want)
	}
	// A second device with an empty store gets the same items from null.
	other := e.signIn("a@example.com", "tablet").AccessToken
	r2 := e.syncOK(other, req(nil, nil))
	if r2.Cursor != "9" || len(r2.Changes.EpisodeStates) != 2 || r2.Changes.Queue == nil || len(r2.Changes.Settings) != 5 {
		t.Errorf("second device: %+v", r2)
	}
}

func TestSyncContinueWithPodcastRoundTripsAsABoolean(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "phone").AccessToken
	e.syncOK(tok, req(nil, map[string]any{"settings": []syncItem{setting("continue_with_podcast", false, nowMS, "phone")}}))
	other := e.signIn("a@example.com", "tablet").AccessToken
	r := e.syncOK(other, req(nil, nil))
	if len(r.Changes.Settings) != 1 || r.Changes.Settings[0]["key"] != "continue_with_podcast" || r.Changes.Settings[0]["value"] != false {
		t.Errorf("settings = %v", r.Changes.Settings)
	}
}

func TestSyncNumbersAreCanonical(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	// 15.0 and 1.0 are accepted as the numbers they are, and come back as such.
	rec := e.syncCall(tok, `{"changes":{"settings":[
		{"key":"skip_back_seconds","value":15.0,"updated_at":1,"device_id":"d"},
		{"key":"playback_speed","value":1.0,"updated_at":1,"device_id":"d"},
		{"key":"playback_speed","value":1.5e0,"updated_at":2,"device_id":"d"}]}}`)
	if rec.Code != 200 {
		t.Fatalf("= %d %s", rec.Code, rec.Body)
	}
	body := rec.Body.String()
	if !strings.Contains(body, `"value":15,`) || !strings.Contains(body, `"value":1.5,`) || strings.Contains(body, `"value":1,`) {
		t.Errorf("body = %s", body)
	}
}

// ---- merge, cursor, pages ----

func TestSyncLastWriterWinsAndTheLoserConverges(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, changes("episode_states", ep(feed, "g", 5000, nowMS, "phone"))))
	// The tablet's older write loses; it gets the phone's item back.
	r := e.syncOK(tablet, req(nil, changes("episode_states", ep(feed, "g", 9000, nowMS-10, "tablet"))))
	if len(r.Changes.EpisodeStates) != 1 || r.Changes.EpisodeStates[0]["position_ms"] != float64(5000) || r.Changes.EpisodeStates[0]["device_id"] != "phone" {
		t.Fatalf("loser got %v", r.Changes.EpisodeStates)
	}
	if r.Cursor != "1" {
		t.Errorf("cursor = %q, a lost merge takes no number", r.Cursor)
	}
	// Equal pair: nothing changes, nothing new comes back.
	r = e.syncOK(phone, req("1", changes("episode_states", ep(feed, "g", 7777, nowMS, "phone"))))
	if r.Cursor != "1" || len(r.Changes.EpisodeStates) != 0 {
		t.Errorf("equal pair: %+v", r)
	}
	// A newer write from the tablet wins and reaches the phone.
	e.syncOK(tablet, req("1", changes("episode_states", ep(feed, "g", 9000, nowMS+1, "tablet"))))
	r = e.syncOK(phone, req("1", nil))
	if r.Cursor != "2" || len(r.Changes.EpisodeStates) != 1 || r.Changes.EpisodeStates[0]["position_ms"] != float64(9000) {
		t.Errorf("phone after the tablet's win: %+v", r)
	}
}

func TestSyncClampsUpdatedAtToTheServerClockPlusTwoMinutes(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	limit := nowMS + 2*60*1000
	r := e.syncOK(tok, req(nil, changes("subscriptions",
		sub("https://a.example/rss", "t", limit, "d"),
		sub("https://b.example/rss", "t", limit+1, "d"),
		sub("https://c.example/rss", "t", nowMS+365*24*3600*1000, "d"),
	)))
	got := map[string]float64{}
	for _, s := range r.Changes.Subscriptions {
		got[s["feed_url"].(string)] = s["updated_at"].(float64)
	}
	if got["https://a.example/rss"] != float64(limit) || got["https://b.example/rss"] != float64(nowMS) || got["https://c.example/rss"] != float64(nowMS) {
		t.Errorf("updated_at = %v, limit %d, now %d", got, limit, nowMS)
	}
}

func TestSyncCursorFlow(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, changes("subscriptions", sub("https://a.example/rss", "a", nowMS, "d"), sub("https://b.example/rss", "b", nowMS, "d"))))
	if r.Cursor != "2" || len(r.Changes.Subscriptions) != 2 {
		t.Fatalf("first: %+v", r)
	}
	// The own items come back after an older cursor, not after the new one.
	r = e.syncOK(tok, req("1", nil))
	if r.Cursor != "2" || len(r.Changes.Subscriptions) != 1 || r.Changes.Subscriptions[0]["title"] != "b" {
		t.Errorf("from 1: %+v", r)
	}
	r = e.syncOK(tok, req("2", nil))
	if r.Cursor != "2" || r.More || len(r.Changes.Subscriptions) != 0 {
		t.Errorf("from 2: %+v", r)
	}
	r = e.syncOK(tok, req("0", nil))
	if r.Cursor != "2" || len(r.Changes.Subscriptions) != 2 {
		t.Errorf("from 0: %+v", r)
	}
}

func TestSyncPagesOf500AcrossKinds(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	var subs, eps []syncItem
	for i := 0; i < 300; i++ {
		subs = append(subs, sub(fmt.Sprintf("https://f%d.example/rss", i), "t", nowMS, "d"))
	}
	for i := 0; i < 300; i++ {
		eps = append(eps, ep(feed, fmt.Sprintf("g%d", i), int64(i), nowMS, "d"))
	}
	e.syncOK(tok, req(nil, map[string]any{"subscriptions": subs, "episode_states": eps}))
	p1 := e.syncOK(tok, req(nil, nil))
	n1 := len(p1.Changes.Subscriptions) + len(p1.Changes.EpisodeStates)
	if n1 != 500 || !p1.More || p1.Cursor != "500" || len(p1.Changes.Subscriptions) != 300 || len(p1.Changes.EpisodeStates) != 200 {
		t.Fatalf("page 1: %d items (%d subs), more %v, cursor %s", n1, len(p1.Changes.Subscriptions), p1.More, p1.Cursor)
	}
	p2 := e.syncOK(tok, req(p1.Cursor, nil))
	if n := len(p2.Changes.Subscriptions) + len(p2.Changes.EpisodeStates); n != 100 || p2.More || p2.Cursor != "600" || len(p2.Changes.EpisodeStates) != 100 {
		t.Fatalf("page 2: %d items, more %v, cursor %s", n, p2.More, p2.Cursor)
	}
	// Changes sent while paging come back with the first page of the next call.
	p3 := e.syncOK(tok, req(p2.Cursor, changes("subscriptions", sub("https://new.example/rss", "n", nowMS, "d"))))
	if p3.Cursor != "601" || len(p3.Changes.Subscriptions) != 1 {
		t.Errorf("page 3: %+v", p3)
	}
}

func TestSyncRefusesBadCursors(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("subscriptions", sub("https://a.example/rss", "a", nowMS, "d"))))
	for _, c := range []string{"", "abc", "-1", "+1", "01", "1.5", " 1", "1 ", "0x1", "2", "99", "99999999999999999999", "9223372036854775808", "１"} {
		t.Run("cursor "+strconv.Quote(c), func(t *testing.T) {
			rec := e.syncCall(tok, req(c, changes("subscriptions", sub("https://never.example/rss", "x", nowMS, "d"))))
			e.wantError(rec, 400, "invalid_cursor")
			if strings.Contains(rec.Body.String(), "never.example") {
				t.Error("the answer echoes the request")
			}
		})
	}
	// Nothing was applied by any of them.
	r := e.syncOK(tok, req(nil, nil))
	if r.Cursor != "1" || len(r.Changes.Subscriptions) != 1 {
		t.Errorf("state after refused cursors: %+v", r)
	}
	// A cursor of the wrong JSON type is a malformed request, not a cursor.
	e.wantError(e.syncCall(tok, `{"cursor":1}`), 400, "invalid_request")
}

// ---- validation ----

func TestSyncRejectsInvalidRequestsAndAppliesNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	good := sub("https://good.example/rss", "good", nowMS, "d")
	long := func(n int) string { return strings.Repeat("a", n) }
	one := func(k string, it syncItem) map[string]any { return changes(k, good, it) }
	without := func(it syncItem, field string) syncItem {
		c := syncItem{}
		for k, v := range it {
			if k != field {
				c[k] = v
			}
		}
		return c
	}
	with := func(it syncItem, field string, v any) syncItem {
		c := syncItem{}
		for k, x := range it {
			c[k] = x
		}
		c[field] = v
		return c
	}
	s0 := sub(feed, "t", nowMS, "d")
	e0 := ep(feed, "g", 0, nowMS, "d")
	q := func(items ...syncItem) map[string]any {
		return map[string]any{"subscriptions": []syncItem{good}, "queue": syncItem{"items": items, "updated_at": nowMS, "device_id": "d"}}
	}
	manyQueue := func(n int) []syncItem {
		var its []syncItem
		for i := 0; i < n; i++ {
			its = append(its, syncItem{"feed_url": feed, "guid": fmt.Sprint(i)})
		}
		return its
	}
	manySubs := func(n int) map[string]any {
		var its []syncItem
		for i := 0; i < n; i++ {
			its = append(its, sub(fmt.Sprintf("https://f%d.example/rss", i), "t", nowMS, "d"))
		}
		return map[string]any{"subscriptions": its}
	}
	st := func(key string, v any) map[string]any {
		return map[string]any{"subscriptions": []syncItem{good}, "settings": []syncItem{setting(key, v, nowMS, "d")}}
	}
	cases := map[string]any{
		"not json":             "{nope",
		"empty body":           "",
		"array body":           "[]",
		"trailing data":        `{"changes":{}} {}`,
		"changes not object":   map[string]any{"changes": []int{}},
		"subscriptions string": map[string]any{"changes": map[string]any{"subscriptions": "x"}},
		"null item":            `{"changes":{"subscriptions":[null]}}`,
		"queue not object":     map[string]any{"changes": map[string]any{"queue": []int{}}},

		"1001 items": req(nil, manySubs(1001)),
		"1000 items and a queue": req(nil, map[string]any{"subscriptions": manySubs(1000)["subscriptions"],
			"queue": syncItem{"items": []syncItem{}, "updated_at": nowMS, "device_id": "d"}}),

		"subscription without feed_url":   req(nil, one("subscriptions", without(s0, "feed_url"))),
		"subscription without title":      req(nil, one("subscriptions", without(s0, "title"))),
		"subscription without added_at":   req(nil, one("subscriptions", without(s0, "added_at"))),
		"subscription without removed":    req(nil, one("subscriptions", without(s0, "removed"))),
		"subscription without updated_at": req(nil, one("subscriptions", without(s0, "updated_at"))),
		"subscription without device_id":  req(nil, one("subscriptions", without(s0, "device_id"))),
		"feed_url ftp":                    req(nil, one("subscriptions", with(s0, "feed_url", "ftp://f.example/rss"))),
		"feed_url file":                   req(nil, one("subscriptions", with(s0, "feed_url", "file:///etc/passwd"))),
		"feed_url javascript":             req(nil, one("subscriptions", with(s0, "feed_url", "javascript:alert(1)"))),
		"feed_url no host":                req(nil, one("subscriptions", with(s0, "feed_url", "https://"))),
		"feed_url relative":               req(nil, one("subscriptions", with(s0, "feed_url", "/rss"))),
		"feed_url empty":                  req(nil, one("subscriptions", with(s0, "feed_url", ""))),
		"feed_url with space":             req(nil, one("subscriptions", with(s0, "feed_url", "https://f.example/a b"))),
		"feed_url with newline":           req(nil, one("subscriptions", with(s0, "feed_url", "https://f.example/a\nb"))),
		"feed_url 2049 bytes":             req(nil, one("subscriptions", with(s0, "feed_url", "https://f.example/"+long(2049-len("https://f.example/"))))),
		"title 513 characters":            req(nil, one("subscriptions", with(s0, "title", strings.Repeat("ñ", 513)))),
		"title with NUL":                  req(nil, one("subscriptions", with(s0, "title", "a\u0000b"))),
		"title number":                    req(nil, one("subscriptions", with(s0, "title", 5))),
		"removed string":                  req(nil, one("subscriptions", with(s0, "removed", "false"))),
		"removed null":                    req(nil, one("subscriptions", with(s0, "removed", nil))),
		"added_at negative":               req(nil, one("subscriptions", with(s0, "added_at", -1))),
		"updated_at negative":             req(nil, one("subscriptions", with(s0, "updated_at", -1))),
		"updated_at string":               req(nil, one("subscriptions", with(s0, "updated_at", "1"))),
		"updated_at fraction":             req(nil, one("subscriptions", with(s0, "updated_at", 1.5))),
		"updated_at beyond int64":         `{"changes":{"subscriptions":[{"feed_url":"https://f.example/rss","title":"t","added_at":1,"removed":false,"updated_at":9223372036854775808,"device_id":"d"}]}}`,
		"device_id empty":                 req(nil, one("subscriptions", with(s0, "device_id", ""))),
		"device_id 65 characters":         req(nil, one("subscriptions", with(s0, "device_id", long(65)))),
		"device_id control character":     req(nil, one("subscriptions", with(s0, "device_id", "a\tb"))),
		"device_id NUL":                   req(nil, one("subscriptions", with(s0, "device_id", "a\u0000"))),

		"episode without guid":         req(nil, one("episode_states", without(e0, "guid"))),
		"episode guid empty":           req(nil, one("episode_states", with(e0, "guid", ""))),
		"episode guid 1025 bytes":      req(nil, one("episode_states", with(e0, "guid", long(1025)))),
		"episode guid with NUL":        req(nil, one("episode_states", with(e0, "guid", "a\u0000b"))),
		"episode key beyond 2500":      req(nil, one("episode_states", with(with(e0, "feed_url", "https://f.example/"+long(2048-len("https://f.example/"))), "guid", long(453)))),
		"episode without position_ms":  req(nil, one("episode_states", without(e0, "position_ms"))),
		"episode position_ms negative": req(nil, one("episode_states", with(e0, "position_ms", -1))),
		"episode position_ms fraction": req(nil, one("episode_states", with(e0, "position_ms", 0.5))),
		"episode without played":       req(nil, one("episode_states", without(e0, "played"))),
		"episode played_at negative":   req(nil, one("episode_states", with(e0, "played_at", -5))),
		"episode played_at string":     req(nil, one("episode_states", with(e0, "played_at", "x"))),
		"episode bad feed_url":         req(nil, one("episode_states", with(e0, "feed_url", "ftp://x/y"))),

		"queue 501 entries":        req(nil, q(manyQueue(501)...)),
		"queue entry without guid": req(nil, q(syncItem{"feed_url": feed})),
		"queue entry empty guid":   req(nil, q(syncItem{"feed_url": feed, "guid": ""})),
		"queue entry bad feed_url": req(nil, q(syncItem{"feed_url": "ftp://x", "guid": "g"})),
		"queue without items":      req(nil, map[string]any{"subscriptions": []syncItem{good}, "queue": syncItem{"updated_at": nowMS, "device_id": "d"}}),
		"queue items null":         req(nil, map[string]any{"subscriptions": []syncItem{good}, "queue": syncItem{"items": nil, "updated_at": nowMS, "device_id": "d"}}),
		"queue without device_id":  req(nil, map[string]any{"subscriptions": []syncItem{good}, "queue": syncItem{"items": []syncItem{}, "updated_at": nowMS}}),
		"queue negative time":      req(nil, map[string]any{"subscriptions": []syncItem{good}, "queue": syncItem{"items": []syncItem{}, "updated_at": -1, "device_id": "d"}}),

		"setting unknown key":          req(nil, st("volume", 1)),
		"setting empty key":            req(nil, st("", 1)),
		"setting without key":          req(nil, map[string]any{"settings": []syncItem{{"value": 1, "updated_at": 1, "device_id": "d"}}}),
		"setting without value":        req(nil, map[string]any{"settings": []syncItem{{"key": "playback_speed", "updated_at": 1, "device_id": "d"}}}),
		"playback_speed 0.49":          req(nil, st("playback_speed", 0.49)),
		"playback_speed 3.01":          req(nil, st("playback_speed", 3.01)),
		"playback_speed zero":          req(nil, st("playback_speed", 0)),
		"playback_speed negative":      req(nil, st("playback_speed", -1)),
		"playback_speed string":        req(nil, st("playback_speed", "1.5")),
		"playback_speed null":          req(nil, st("playback_speed", nil)),
		"playback_speed bool":          req(nil, st("playback_speed", true)),
		"playback_speed huge":          `{"changes":{"settings":[{"key":"playback_speed","value":1e999,"updated_at":1,"device_id":"d"}]}}`,
		"skip_back 20":                 req(nil, st("skip_back_seconds", 20)),
		"skip_back 90":                 req(nil, st("skip_back_seconds", 90)),
		"skip_back fraction":           req(nil, st("skip_back_seconds", 15.5)),
		"skip_back string":             req(nil, st("skip_back_seconds", "15")),
		"skip_forward 5":               req(nil, st("skip_forward_seconds", 5)),
		"skip_forward 60.5":            req(nil, st("skip_forward_seconds", 60.5)),
		"autoplay string":              req(nil, st("autoplay_queue", "true")),
		"autoplay number":              req(nil, st("autoplay_queue", 1)),
		"autoplay null":                req(nil, st("autoplay_queue", nil)),
		"continue_with_podcast string": req(nil, st("continue_with_podcast", "true")),
		"continue_with_podcast number": req(nil, st("continue_with_podcast", 1)),
		"continue_with_podcast null":   req(nil, st("continue_with_podcast", nil)),
		"headset other":                req(nil, st("headset_buttons", "volume")),
		"headset upper-case":           req(nil, st("headset_buttons", "Skip")),
		"headset number":               req(nil, st("headset_buttons", 1)),
		"headset empty":                req(nil, st("headset_buttons", "")),
		"setting device_id too long":   req(nil, map[string]any{"settings": []syncItem{setting("autoplay_queue", true, 1, long(65))}}),
		"valid item then invalid item": req(nil, map[string]any{"subscriptions": []syncItem{good, with(s0, "feed_url", "ftp://x")}}),
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, body)
			e.wantError(rec, 400, "invalid_request")
		})
	}
	// Nothing from any refused request was stored.
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 {
		t.Errorf("a refused request changed the account: %+v", r)
	}
}

func TestSyncAcceptsTheLimits(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	long := func(n int) string { return strings.Repeat("a", n) }
	feed2048 := "https://f.example/" + long(2048-len("https://f.example/"))
	// n subscriptions, the last with the longest feed URL, title and device id.
	body := func(n int) map[string]any {
		var subs []syncItem
		for i := 0; i < n-1; i++ {
			subs = append(subs, sub(fmt.Sprintf("https://f%d.example/rss", i), "t", 0, "d"))
		}
		subs = append(subs, sub(feed2048, strings.Repeat("ñ", 512), 0, long(64)))
		var qi []syncItem
		for i := 0; i < 500; i++ {
			qi = append(qi, syncItem{"feed_url": feed, "guid": fmt.Sprint(i)})
		}
		return req(nil, map[string]any{
			"subscriptions": subs,
			"episode_states": []syncItem{
				ep(feed, long(1024), 0, 0, "d"),
				ep(feed2048, long(452), 0, 0, "d"), // 2048 + 452 = 2500 bytes together
			},
			"queue":    syncItem{"items": qi, "updated_at": 0, "device_id": "d"},
			"settings": []syncItem{setting("playback_speed", 0.5, 0, "d")},
		})
	}
	// n + 2 episode states + the queue + 1 setting = n + 4 items.
	e.wantError(e.syncCall(tok, body(997)), 400, "invalid_request") // 1001
	rec := e.syncCall(tok, body(996))                               // 1000
	if rec.Code != 200 {
		t.Fatalf("1000 items = %d %s", rec.Code, rec.Body)
	}
	r := decode[syncResp](t, rec)
	if !r.More || r.Cursor != "500" { // the answer is paged: 500 of the 1000 items
		t.Errorf("more %v cursor %s", r.More, r.Cursor)
	}
	for _, v := range []struct {
		k string
		v any
	}{{"playback_speed", 3.0}, {"playback_speed", 0.5}, {"skip_back_seconds", 5}, {"skip_back_seconds", 60}, {"skip_forward_seconds", 10}, {"skip_forward_seconds", 90}, {"autoplay_queue", false}, {"continue_with_podcast", true}, {"continue_with_podcast", false}, {"headset_buttons", "skip"}} {
		if rec := e.syncCall(tok, req(nil, map[string]any{"settings": []syncItem{setting(v.k, v.v, 1, "d")}})); rec.Code != 200 {
			t.Errorf("%s=%v = %d %s", v.k, v.v, rec.Code, rec.Body)
		}
	}
}

func TestSyncBodyLimitIsOneMiB(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	raw, _ := json.Marshal(req(nil, changes("subscriptions", sub(feed, "t", nowMS, "d"))))
	pad := func(n int) string { return string(raw) + strings.Repeat(" ", n-len(raw)) }
	if rec := e.syncCall(tok, pad(1<<20)); rec.Code != 200 {
		t.Errorf("exactly 1 MiB = %d %s", rec.Code, rec.Body)
	}
	e.wantError(e.syncCall(tok, pad(1<<20+1)), 400, "invalid_request")
}

// ---- store failures and logs ----

func TestSyncStoreFailureIs500WithAFixedBody(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.st.FailAfter(1, errors.New("driver: connection to db.internal.example (user secret-user) failed"))
	rec := e.syncCall(tok, req(nil, nil))
	e.wantError(rec, 500, "internal_error")
	if rec.Body.String() != `{"error":{"code":"internal_error","message":"internal error"}}`+"\n" {
		t.Errorf("body = %q", rec.Body)
	}
	if !strings.Contains(e.logs.String(), "sync") || strings.Contains(e.logs.String(), "db.internal") || strings.Contains(e.logs.String(), "secret-user") {
		t.Errorf("logs = %s", e.logs)
	}
}

func TestSyncNeverLogsPayloadsEmailsURLsOrTokens(t *testing.T) {
	e := newEnv(t)
	const email = "private-person@example.com"
	tr := e.signIn(email, "Secret Phone Name")
	secrets := []string{email, "Secret Phone Name", tr.AccessToken, tr.RefreshToken,
		"https://tokens.example/feed?token=SECRETTOKEN", "SECRETGUID", "SECRETTITLE", "secretdevice", "SECRETVALUE"}
	feedURL := "https://tokens.example/feed?token=SECRETTOKEN"
	items := changes("subscriptions", sub(feedURL, "SECRETTITLE", nowMS, "secretdevice"))
	items["episode_states"] = []syncItem{ep(feedURL, "SECRETGUID", 5, nowMS, "secretdevice")}
	e.syncOK(tr.AccessToken, req(nil, items))
	e.syncCall(tr.AccessToken, req("7", items))                                                  // invalid_cursor
	e.syncCall(tr.AccessToken, req(nil, changes("settings", setting("SECRETVALUE", 1, 1, "d")))) // invalid_request
	e.syncCall(tr.AccessToken, `{"changes": "SECRETVALUE`)                                       // malformed
	e.st.FailAfter(1, errors.New("boom "+feedURL+" SECRETGUID"))
	e.syncCall(tr.AccessToken, req(nil, items)) // store failure
	for _, s := range secrets {
		if strings.Contains(e.logs.String(), s) {
			t.Errorf("logs contain %q:\n%s", s, e.logs)
		}
	}
}

// ---- concurrency ----

func TestConcurrentSyncRequestsOfOneUser(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	const workers, each = 8, 5
	var wg sync.WaitGroup
	cursors := make([]string, workers)
	for w := 0; w < workers; w++ {
		wg.Go(func() {
			var eps []syncItem
			for i := 0; i < each; i++ {
				eps = append(eps, ep(feed, fmt.Sprintf("w%d-%d", w, i), int64(i), nowMS, fmt.Sprintf("dev%d", w)))
			}
			rec := e.syncCall(tok, req(nil, changes("episode_states", eps...)))
			if rec.Code != 200 {
				t.Errorf("worker %d: %d %s", w, rec.Code, rec.Body)
				return
			}
			cursors[w] = decode[syncResp](t, rec).Cursor
		})
	}
	wg.Wait()
	r := e.syncOK(tok, req(nil, nil))
	if r.Cursor != strconv.Itoa(workers*each) || len(r.Changes.EpisodeStates) != workers*each {
		t.Errorf("cursor %s with %d items, want %d", r.Cursor, len(r.Changes.EpisodeStates), workers*each)
	}
}

func TestSyncTimeUsesTheServerClock(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.clock.advance(90 * time.Second)
	if got := e.syncOK(tok, req(nil, nil)).ServerTime; got != nowMS+90_000 {
		t.Errorf("server_time = %d, want %d", got, nowMS+90_000)
	}
}

func TestSyncKeysMatchExactlyAndNullsAreRefusedWhereNotNullable(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	const item = `{"feed_url":"https://f.example/rss","title":"t","added_at":0,"removed":false,"updated_at":1,"device_id":"d"}`
	refused := map[string]string{
		"root null":                   `null`,
		"changes null":                `{"changes":null}`,
		"subscriptions null":          `{"changes":{"subscriptions":null}}`,
		"episode_states null":         `{"changes":{"episode_states":null}}`,
		"settings null":               `{"changes":{"settings":null}}`,
		"settings null after an item": `{"changes":{"subscriptions":[` + item + `],"settings":null}}`,
		"queue items value null":      `{"changes":{"queue":{"items":[null],"updated_at":1,"device_id":"d"}}}`,
		"userinfo user only":          `{"changes":{"subscriptions":[` + strings.Replace(item, "https://f", "https://user@f", 1) + `]}}`,
		"userinfo user and password":  `{"changes":{"subscriptions":[` + strings.Replace(item, "https://f", "https://user:pw@f", 1) + `]}}`,
		"empty userinfo":              `{"changes":{"subscriptions":[` + strings.Replace(item, "https://f", "https://@f", 1) + `]}}`,
		"userinfo in an episode":      `{"changes":{"episode_states":[{"feed_url":"http://u:p@f.example/rss","guid":"g","position_ms":0,"played":false,"updated_at":1,"device_id":"d"}]}}`,
		"userinfo in a queue entry":   `{"changes":{"queue":{"items":[{"feed_url":"http://u:p@f.example/rss","guid":"g"}],"updated_at":1,"device_id":"d"}}}`,
		"upper-case key is not a key": `{"changes":{"subscriptions":[{"FEED_URL":"https://f.example/rss","TITLE":"t","ADDED_AT":0,"REMOVED":false,"UPDATED_AT":1,"DEVICE_ID":"d"}]}}`,
	}
	for name, body := range refused {
		t.Run("refused: "+name, func(t *testing.T) {
			e.wantError(e.syncCall(tok, body), 400, "invalid_request")
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	// Omitted means none; unknown keys, also case variants, are ignored.
	for name, body := range map[string]string{
		"nothing":                   `{}`,
		"null cursor and queue":     `{"cursor":null,"changes":{"queue":null}}`,
		"upper-case wrapper":        `{"CHANGES":{"subscriptions":null},"Cursor":"99"}`,
		"unknown key in the middle": `{"changes":{"future":null,"subscriptions":[]}}`,
	} {
		t.Run("accepted: "+name, func(t *testing.T) {
			if rec := e.syncCall(tok, body); rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
	// A case variant never overwrites the real field, and a URL with a query token is kept as is.
	body := `{"changes":{"subscriptions":[{"feed_url":"https://f.example/rss?token=abc","title":"real","TITLE":"shadow","Title":"other","added_at":0,"removed":false,"updated_at":1,"device_id":"d","new_field":1}]}}`
	r := e.syncOK(tok, body)
	if len(r.Changes.Subscriptions) != 1 || r.Changes.Subscriptions[0]["title"] != "real" || r.Changes.Subscriptions[0]["feed_url"] != "https://f.example/rss?token=abc" {
		t.Errorf("subscriptions = %v", r.Changes.Subscriptions)
	}
}

func TestSettingNumbersAreValidatedExactly(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	refuse := func(key, value string) {
		t.Helper()
		body := `{"changes":{"settings":[{"key":"` + key + `","value":` + value + `,"updated_at":1,"device_id":"d"}]}}`
		if rec := e.syncCall(tok, body); rec.Code != 400 {
			t.Errorf("%s=%s = %d %s, want 400", key, value, rec.Code, rec.Body)
		}
	}
	for _, v := range []string{"15.0000000000000001", "14.9999999999999999", "15.5", "0.15e2x"} {
		refuse("skip_back_seconds", v)
	}
	for _, v := range []string{"0.49999999999999999", "3.0000000000000001", "0.4999", "1e999999999", "1e-999999999", "0." + strings.Repeat("0", 40) + "1", strings.Repeat("1", 40)} {
		refuse("playback_speed", v)
	}
	refuse("skip_forward_seconds", "90.00000000000000001")
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	// Valid values still work and are stored canonically.
	rec := e.syncCall(tok, `{"changes":{"settings":[
		{"key":"skip_back_seconds","value":15.000,"updated_at":1,"device_id":"d"},
		{"key":"skip_forward_seconds","value":1e1,"updated_at":1,"device_id":"d"},
		{"key":"playback_speed","value":3.0,"updated_at":1,"device_id":"d"}]}}`)
	body := rec.Body.String()
	if rec.Code != 200 || !strings.Contains(body, `"value":15,`) || !strings.Contains(body, `"value":10,`) || !strings.Contains(body, `"value":3,`) {
		t.Errorf("= %d %s", rec.Code, body)
	}
}

// The account routes share the body decoder: keys match exactly there too.
func TestAccountRoutesMatchKeysExactly(t *testing.T) {
	e := newEnv(t)
	e.wantError(e.call("POST", "/v1/auth/code", `{"EMAIL":"a@example.com"}`, nil), 400, "invalid_request")
	e.wantError(e.call("POST", "/v1/auth/code", `null`, nil), 400, "invalid_request")
	if e.mail.count() != 0 {
		t.Error("a mail was sent for a request without a known key")
	}
	if rec := e.call("POST", "/v1/auth/code", `{"email":"a@example.com","Email":"b@example.com","extra":1}`, nil); rec.Code != 202 || e.mail.last(t).To != "a@example.com" {
		t.Errorf("= %d, to %q", rec.Code, e.mail.last(t).To)
	}
	code := e.mail.lastCode(t)
	e.wantError(e.call("POST", "/v1/auth/token", map[string]string{"EMAIL": "a@example.com", "CODE": code}, nil), 400, "invalid_request")
	rec := e.call("POST", "/v1/auth/token", `{"email":"a@example.com","code":"`+code+`","device_name":"Phone","Device_Name":"x"}`, nil)
	if rec.Code != 200 {
		t.Fatalf("token = %d %s", rec.Code, rec.Body)
	}
	tr := decode[tokenResp](t, rec)
	e.wantError(e.call("POST", "/v1/auth/refresh", `{"REFRESH_TOKEN":"`+tr.RefreshToken+`"}`, nil), 400, "invalid_request")
	if rec := e.call("POST", "/v1/auth/refresh", `{"refresh_token":"`+tr.RefreshToken+`"}`, nil); rec.Code != 200 {
		t.Errorf("refresh = %d %s", rec.Code, rec.Body)
	}
}
