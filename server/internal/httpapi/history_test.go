package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

const histEp = "https://cdn.example.com/ep1.mp3"

func hist(url, guid string, listened, at int64, dev string) syncItem {
	return syncItem{
		"feed_url": url, "guid": guid, "listened_at": listened, "episode_title": "Episode 1", "podcast_title": "Show",
		"image_url": "https://img.example.com/a.jpg", "enclosure_url": histEp, "duration_ms": 3600000,
		"published_at": nil, "removed": false, "updated_at": at, "device_id": dev,
	}
}

func histWith(it syncItem, kv ...any) syncItem {
	c := syncItem{}
	for k, v := range it {
		c[k] = v
	}
	for i := 0; i < len(kv); i += 2 {
		c[kv[i].(string)] = kv[i+1]
	}
	return c
}

func TestHistoryRoundTrip(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	pub := histWith(hist(feed, "ep2", 1700000000000, nowMS, "phone"), "published_at", 1699990000000, "image_url", "")
	r := e.syncOK(phone, req(nil, map[string]any{"history": []syncItem{hist(feed, "ep1", 1700000001000, nowMS, "phone"), pub}}))
	if r.Cursor != "2" || r.More || len(r.Changes.History) != 2 {
		t.Fatalf("cursor %q more %v, %v", r.Cursor, r.More, r.Changes.History)
	}
	rec := e.syncCall(tablet, req(nil, nil))
	body := rec.Body.String()
	for _, want := range []string{
		fmt.Sprintf(`"history":[{"feed_url":%q,"guid":"ep1","listened_at":1700000001000,"episode_title":"Episode 1","podcast_title":"Show","image_url":"https://img.example.com/a.jpg","enclosure_url":%q,"duration_ms":3600000,"published_at":null,"removed":false,"updated_at":%d,"device_id":"phone"}`, feed, histEp, nowMS),
		fmt.Sprintf(`{"feed_url":%q,"guid":"ep2","listened_at":1700000000000,"episode_title":"Episode 1","podcast_title":"Show","image_url":"","enclosure_url":%q,"duration_ms":3600000,"published_at":1699990000000,"removed":false,`, feed, histEp),
	} {
		if rec.Code != 200 || !strings.Contains(body, want) {
			t.Errorf("= %d, body lacks %s:\n%s", rec.Code, want, body)
		}
	}
	if strings.Contains(body, `"subscriptions":[{`) || strings.Contains(body, `"episode_states":[{`) {
		t.Errorf("other kinds leaked: %s", body)
	}
}

func TestHistoryLastWriterWinsAndTombstone(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("history", hist(feed, "g", 100, nowMS, "b"))))
	// Older stamp ignored: takes no sequence number.
	r := e.syncOK(tok, req(nil, changes("history", histWith(hist(feed, "g", 200, nowMS-1, "z"), "episode_title", "older"))))
	if r.Cursor != "1" || len(r.Changes.History) != 1 || r.Changes.History[0]["listened_at"] != float64(100) || r.Changes.History[0]["episode_title"] != "Episode 1" {
		t.Fatalf("older change applied: %+v", r)
	}
	// Equal stamp changes nothing; a greater device id at the same time wins.
	r = e.syncOK(tok, req(nil, changes("history", histWith(hist(feed, "g", 300, nowMS, "b"), "episode_title", "same"))))
	if r.Cursor != "1" {
		t.Fatalf("equal stamp applied: %+v", r)
	}
	r = e.syncOK(tok, req("1", changes("history", histWith(hist(feed, "g", 300, nowMS, "c"), "episode_title", "tie"))))
	if r.Cursor != "2" || len(r.Changes.History) != 1 || r.Changes.History[0]["episode_title"] != "tie" {
		t.Fatalf("tie-break: %+v", r)
	}
	// Tombstone wins by stamp and travels as removed: true.
	r = e.syncOK(tok, req("2", changes("history", histWith(hist(feed, "g", 300, nowMS+5, "c"), "removed", true))))
	if r.Cursor != "3" || len(r.Changes.History) != 1 || r.Changes.History[0]["removed"] != true {
		t.Fatalf("tombstone: %+v", r)
	}
	// A listen after the removal (newer stamp) brings the entry back.
	r = e.syncOK(tok, req("3", changes("history", hist(feed, "g", 400, nowMS+9, "c"))))
	if r.Cursor != "4" || r.Changes.History[0]["removed"] != false || r.Changes.History[0]["listened_at"] != float64(400) {
		t.Fatalf("relisten: %+v", r)
	}
	// Same GUID in another feed is another entry.
	r = e.syncOK(tok, req("4", changes("history", hist("https://other.example/rss", "g", 1, nowMS, "c"))))
	if r.Cursor != "5" {
		t.Fatalf("other feed: %+v", r)
	}
}

func TestHistoryRejectsInvalidItemsAndAppliesNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	good := sub("https://good.example/rss", "good", nowMS, "d")
	base := hist(feed, "g", 1, nowMS, "d")
	without := func(field string) syncItem {
		c := syncItem{}
		for k, v := range base {
			if k != field {
				c[k] = v
			}
		}
		return c
	}
	long := func(n int) string { return strings.Repeat("a", n) }
	bad := map[string]syncItem{
		"missing feed_url":         without("feed_url"),
		"missing guid":             without("guid"),
		"missing listened_at":      without("listened_at"),
		"missing episode_title":    without("episode_title"),
		"missing podcast_title":    without("podcast_title"),
		"missing image_url":        without("image_url"),
		"missing enclosure_url":    without("enclosure_url"),
		"missing duration_ms":      without("duration_ms"),
		"missing removed":          without("removed"),
		"missing updated_at":       without("updated_at"),
		"missing device_id":        without("device_id"),
		"null listened_at":         histWith(base, "listened_at", nil),
		"feed credentials":         histWith(base, "feed_url", "https://u:p@f.example/rss"),
		"feed user only":           histWith(base, "feed_url", "https://u@f.example/rss"),
		"feed not http":            histWith(base, "feed_url", "ftp://f.example/rss"),
		"feed too long":            histWith(base, "feed_url", "https://f.example/"+long(2040)),
		"empty guid":               histWith(base, "guid", ""),
		"guid too long":            histWith(base, "guid", long(1025)),
		"key too long":             histWith(base, "feed_url", "https://f.example/"+long(2020), "guid", long(1000)),
		"guid NUL":                 histWith(base, "guid", "a\x00b"),
		"enclosure credentials":    histWith(base, "enclosure_url", "https://u:p@cdn.example/e.mp3"),
		"enclosure empty":          histWith(base, "enclosure_url", ""),
		"enclosure not http":       histWith(base, "enclosure_url", "file:///e.mp3"),
		"enclosure too long":       histWith(base, "enclosure_url", "https://c.example/"+long(2040)),
		"image credentials":        histWith(base, "image_url", "https://u:p@img.example/a.jpg"),
		"image not http":           histWith(base, "image_url", "javascript:alert(1)"),
		"image too long":           histWith(base, "image_url", "https://i.example/"+long(2040)),
		"episode title too long":   histWith(base, "episode_title", long(513)),
		"podcast title too long":   histWith(base, "podcast_title", long(513)),
		"episode title NUL":        histWith(base, "episode_title", "a\x00"),
		"podcast title NUL":        histWith(base, "podcast_title", "a\x00"),
		"negative listened_at":     histWith(base, "listened_at", -1),
		"negative duration":        histWith(base, "duration_ms", -1),
		"negative published_at":    histWith(base, "published_at", -1),
		"negative updated_at":      histWith(base, "updated_at", -1),
		"empty device":             histWith(base, "device_id", ""),
		"device too long":          histWith(base, "device_id", long(65)),
		"fractional listened_at":   histWith(base, "listened_at", 1.5),
		"string listened_at":       histWith(base, "listened_at", "1"),
		"removed not a boolean":    histWith(base, "removed", "yes"),
		"upper-case key is no key": {"FEED_URL": feed, "GUID": "g"},
	}
	for name, it := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"subscriptions": []syncItem{good}, "history": []syncItem{it}}))
			e.wantError(rec, 400, "invalid_request")
			if strings.Contains(rec.Body.String(), "u:p@") || strings.Contains(rec.Body.String(), "javascript") {
				t.Errorf("message repeats a value: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 || len(r.Changes.History) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	// Limits are inclusive.
	ok := map[string]syncItem{
		"empty titles and image": histWith(base, "episode_title", "", "podcast_title", "", "image_url", ""),
		"512 character titles":   histWith(base, "episode_title", strings.Repeat("é", 512), "podcast_title", long(512)),
		"2048 byte URLs":         histWith(base, "enclosure_url", "https://c.example/"+long(2048-18), "image_url", "https://i.example/"+long(2048-18)),
		"key of 2500 bytes":      histWith(base, "feed_url", "https://f.example/"+long(2048-19), "guid", long(2500-2048)),
		"zero duration":          histWith(base, "duration_ms", 0, "listened_at", 0, "published_at", 0),
		"token in the query":     histWith(base, "enclosure_url", "https://c.example/e.mp3?token=abc"),
	}
	for name, it := range ok {
		t.Run("accepted: "+name, func(t *testing.T) {
			if rec := e.syncCall(tok, req(nil, map[string]any{"history": []syncItem{it}})); rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestHistoryItemsCountTowardTheRequestLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	mk := func(n int) []syncItem {
		var its []syncItem
		for i := 0; i < n; i++ {
			it := hist(feed, fmt.Sprint(i), 1, nowMS, "d")
			it["episode_title"], it["podcast_title"], it["image_url"] = "", "", ""
			its = append(its, it)
		}
		return its
	}
	if rec := e.syncCall(tok, req(nil, map[string]any{"history": mk(1001)})); rec.Code != 400 {
		t.Errorf("1001 history items = %d, want 400", rec.Code)
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("applied: %+v", r)
	}
	// 999 history + 1 subscription = 1000 is fine; one more is not.
	if rec := e.syncCall(tok, req(nil, map[string]any{"history": mk(999), "subscriptions": []syncItem{sub(feed, "t", nowMS, "d")}})); rec.Code != 200 {
		t.Errorf("1000 items = %d %s", rec.Code, rec.Body)
	}
	e2 := newEnv(t)
	tok2 := e2.signIn("a@example.com", "d").AccessToken
	if rec := e2.syncCall(tok2, req(nil, map[string]any{"history": mk(1000), "queue": syncItem{"items": []syncItem{}, "updated_at": nowMS, "device_id": "d"}})); rec.Code != 400 {
		t.Errorf("1001 items with the queue = %d, want 400", rec.Code)
	}
}

func TestHistoryClearedAtSettingIsSkipped(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	// Not a setting key (an unknown key is skipped, not stored).
	e.syncOK(tok, req(nil, changes("settings", setting("history_cleared_at", "1700000000000", nowMS, "d"))))
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Settings) != 0 {
		t.Fatalf("applied: %+v", r)
	}
}

func TestHistoryGoesWithTheAccount(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("history", hist(feed, "g", 100, nowMS, "d"))))
	if rec := e.call("DELETE", "/v1/account", nil, bearer(tok)); rec.Code != 204 {
		t.Fatal(rec.Code)
	}
	tok2 := e.signIn("a@example.com", "d").AccessToken
	if r := e.syncOK(tok2, req(nil, nil)); r.Cursor != "0" || len(r.Changes.History) != 0 {
		t.Errorf("re-created account: %+v", r)
	}
}

func TestHistoryKeyMatchesExactlyAndNullsAreHandled(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.syncCall(tok, `{"changes":{"history":null}}`), 400, "invalid_request")
	item := `{"feed_url":"https://f.example/rss","guid":"g","listened_at":1,"episode_title":"real","EPISODE_TITLE":"shadow","podcast_title":"p","image_url":"","enclosure_url":"https://c.example/e.mp3","duration_ms":5,"published_at":null,"removed":false,"updated_at":1,"device_id":"d","future":1}`
	r := e.syncOK(tok, `{"changes":{"HISTORY":null,"history":[`+item+`]}}`)
	if len(r.Changes.History) != 1 || r.Changes.History[0]["episode_title"] != "real" || r.Changes.History[0]["published_at"] != nil {
		t.Errorf("history = %v", r.Changes.History)
	}
}

func TestHistoryClampsUpdatedAt(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, changes("history", hist(feed, "g", 1, nowMS+10*60*1000, "d"))))
	if got := r.Changes.History[0]["updated_at"]; got != float64(nowMS) {
		t.Errorf("updated_at = %v, want clamped to %d", got, nowMS)
	}
}

func TestHistoryClampsListenedAt(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	bound := nowMS + 120000
	far := hist(feed, "g", 9000000000000000, nowMS, "d")
	r := e.syncOK(tok, req(nil, changes("history", far, hist(feed, "edge", bound, nowMS, "d"), hist(feed, "past", 5, nowMS, "d"))))
	got := map[any]any{}
	for _, h := range r.Changes.History {
		got[h["guid"]] = h["listened_at"]
	}
	if got["g"] != float64(bound) || got["edge"] != float64(bound) || got["past"] != float64(5) {
		t.Fatalf("listened_at = %v, want g and edge %d", got, bound)
	}
	// An identical retry (equal stamp) changes nothing.
	if r := e.syncOK(tok, req(r.Cursor, changes("history", far))); len(r.Changes.History) != 0 {
		t.Fatalf("retry changed the row: %+v", r.Changes)
	}
}

func TestHistoryURLsRefuseUnicodeSpacesAtomically(t *testing.T) {
	for _, space := range []string{"\u00a0", "\u2003"} {
		for _, field := range []string{"feed_url", "image_url", "enclosure_url"} {
			t.Run(fmt.Sprintf("%s %U", field, []rune(space)[0]), func(t *testing.T) {
				e := newEnv(t)
				tok := e.signIn("a@example.com", "a").AccessToken
				bad := "https://cdn.example/episode" + space + "title.mp3"
				ch := map[string]any{
					"history":       []syncItem{hist(feed, "ok", 1, nowMS, "a"), histWith(hist(feed, "bad", 2, nowMS, "a"), field, bad)},
					"subscriptions": []syncItem{sub(feed, "ok", nowMS, "a")},
				}
				e.wantError(e.syncCall(tok, req(nil, ch)), 400, "invalid_request")
				if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.History)+len(r.Changes.Subscriptions) != 0 {
					t.Fatalf("something was applied: %+v", r)
				}
			})
		}
	}
}

func TestHistoryURLsAcceptFormatCharacters(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "a").AccessToken
	zwnj := "https://example.com/a\u200cb"
	r := e.syncOK(tok, req(nil, changes("history", histWith(hist(zwnj, "g", 1, nowMS, "a"), "enclosure_url", zwnj+".mp3", "image_url", zwnj+".jpg"))))
	if len(r.Changes.History) != 1 || r.Changes.History[0]["feed_url"] != zwnj {
		t.Fatalf("ZWNJ URL not accepted: %+v", r.Changes.History)
	}
}

func TestSubscriptionURLKeepsItsBehaviorWithUnicodeSpaces(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "a").AccessToken
	nbsp := "https://example.com/a\u00a0b"
	r := e.syncOK(tok, req(nil, changes("subscriptions", sub(nbsp, "t", nowMS, "a"))))
	if len(r.Changes.Subscriptions) != 1 || r.Changes.Subscriptions[0]["feed_url"] != nbsp {
		t.Fatalf("subscription with U+00A0 changed behavior: %+v", r.Changes.Subscriptions)
	}
}
