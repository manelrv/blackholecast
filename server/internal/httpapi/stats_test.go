package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

func stat(url, day, dev string, listened, at int64) syncItem {
	return syncItem{
		"day": day, "feed_url": url, "device_id": dev,
		"listened_ms": listened, "speed_saved_ms": 10, "skip_saved_ms": 20, "updated_at": at,
	}
}

func statWith(it syncItem, kv ...any) syncItem { return histWith(it, kv...) }

func TestListeningStatsRoundTrip(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	r := e.syncOK(phone, req(nil, map[string]any{"listening_stats": []syncItem{
		stat(feed, "2026-11-24", "phone", 1000, nowMS), stat(feed, "2026-11-23", "phone", 2000, nowMS),
	}}))
	if r.Cursor != "2" || r.More || len(r.Changes.ListeningStats) != 2 {
		t.Fatalf("cursor %q more %v, %v", r.Cursor, r.More, r.Changes.ListeningStats)
	}
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"listening_stats":[{"day":"2026-11-24","feed_url":%q,"device_id":"phone","listened_ms":1000,"speed_saved_ms":10,"skip_saved_ms":20,"trim_saved_ms":0,"updated_at":%d}`, feed, nowMS)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), want) {
		t.Errorf("= %d, body lacks %s:\n%s", rec.Code, want, rec.Body)
	}
	if strings.Contains(rec.Body.String(), `"history":[{`) || strings.Contains(rec.Body.String(), `"subscriptions":[{`) {
		t.Errorf("other kinds leaked: %s", rec.Body)
	}
}

func TestListeningStatsLastWriterWins(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("listening_stats", stat(feed, "2026-11-24", "b", 100, nowMS))))
	// Older stamp ignored: takes no sequence number.
	r := e.syncOK(tok, req(nil, changes("listening_stats", stat(feed, "2026-11-24", "b", 999, nowMS-1))))
	if r.Cursor != "1" || len(r.Changes.ListeningStats) != 1 || r.Changes.ListeningStats[0]["listened_ms"] != float64(100) {
		t.Fatalf("older change applied: %+v", r)
	}
	// Equal stamp changes nothing.
	r = e.syncOK(tok, req(nil, changes("listening_stats", stat(feed, "2026-11-24", "b", 300, nowMS))))
	if r.Cursor != "1" {
		t.Fatalf("equal stamp applied: %+v", r)
	}
	// A newer stamp wins whole, counters may be any value (the item is replaced).
	r = e.syncOK(tok, req("1", changes("listening_stats", stat(feed, "2026-11-24", "b", 300, nowMS+1))))
	if r.Cursor != "2" || len(r.Changes.ListeningStats) != 1 || r.Changes.ListeningStats[0]["listened_ms"] != float64(300) {
		t.Fatalf("newer: %+v", r)
	}
	// The key is (day, feed, device): each of them makes another item.
	r = e.syncOK(tok, req("2", changes("listening_stats",
		stat(feed, "2026-11-25", "b", 1, nowMS), stat("https://other.example/rss", "2026-11-24", "b", 1, nowMS), stat(feed, "2026-11-24", "c", 1, nowMS))))
	if r.Cursor != "5" || len(r.Changes.ListeningStats) != 3 {
		t.Fatalf("other keys: %+v", r)
	}
}

func TestListeningStatsRejectInvalidItemsAndApplyNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	good := sub("https://good.example/rss", "good", nowMS, "d")
	base := stat(feed, "2026-11-24", "d", 1, nowMS)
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
	const max = 9007199254740991
	bad := map[string]syncItem{
		"missing day":                without("day"),
		"missing feed_url":           without("feed_url"),
		"missing device_id":          without("device_id"),
		"missing listened_ms":        without("listened_ms"),
		"missing speed_saved_ms":     without("speed_saved_ms"),
		"missing skip_saved_ms":      without("skip_saved_ms"),
		"missing updated_at":         without("updated_at"),
		"null listened_ms":           statWith(base, "listened_ms", nil),
		"null day":                   statWith(base, "day", nil),
		"day 2026-02-30":             statWith(base, "day", "2026-02-30"),
		"day 2025-02-29":             statWith(base, "day", "2025-02-29"),
		"day month 13":               statWith(base, "day", "2026-13-01"),
		"day zero":                   statWith(base, "day", "2026-00-10"),
		"day before 2000":            statWith(base, "day", "1999-12-31"),
		"day year 0000":              statWith(base, "day", "0000-01-01"),
		"day empty":                  statWith(base, "day", ""),
		"day no padding":             statWith(base, "day", "2026-1-5"),
		"day with time":              statWith(base, "day", "2026-11-24T00:00:00Z"),
		"day compact":                statWith(base, "day", "20261124"),
		"day slashes":                statWith(base, "day", "2026/11/24"),
		"day trailing space":         statWith(base, "day", "2026-11-24 "),
		"day non ASCII digits":       statWith(base, "day", "２０２６-11-24"),
		"day plus sign":              statWith(base, "day", "+026-11-24"),
		"day a number":               statWith(base, "day", 20261124),
		"feed credentials":           statWith(base, "feed_url", "https://u:p@f.example/rss"),
		"feed user only":             statWith(base, "feed_url", "https://u@f.example/rss"),
		"feed not http":              statWith(base, "feed_url", "ftp://f.example/rss"),
		"feed no host":               statWith(base, "feed_url", "https:///rss"),
		"feed empty":                 statWith(base, "feed_url", ""),
		"feed too long":              statWith(base, "feed_url", "https://f.example/"+long(2040)),
		"feed NBSP":                  statWith(base, "feed_url", "https://f.example/a\u00a0b"),
		"feed EM SPACE":              statWith(base, "feed_url", "https://f.example/a\u2003b"),
		"feed control":               statWith(base, "feed_url", "https://f.example/a\u0085b"),
		"feed ASCII space":           statWith(base, "feed_url", "https://f.example/a b"),
		"empty device":               statWith(base, "device_id", ""),
		"device too long":            statWith(base, "device_id", long(65)),
		"device control":             statWith(base, "device_id", "a\nb"),
		"negative listened_ms":       statWith(base, "listened_ms", -1),
		"negative speed_saved_ms":    statWith(base, "speed_saved_ms", -1),
		"negative skip_saved_ms":     statWith(base, "skip_saved_ms", -1),
		"negative updated_at":        statWith(base, "updated_at", -1),
		"listened_ms over 2^53-1":    statWith(base, "listened_ms", max+1),
		"speed_saved_ms over 2^53-1": statWith(base, "speed_saved_ms", max+1),
		"skip_saved_ms over 2^53-1":  statWith(base, "skip_saved_ms", max+1),
		"fractional listened_ms":     statWith(base, "listened_ms", 1.5),
		"string listened_ms":         statWith(base, "listened_ms", "1"),
		"upper-case key is no key":   {"DAY": "2026-11-24", "FEED_URL": feed},
	}
	for name, it := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"subscriptions": []syncItem{good}, "listening_stats": []syncItem{it}}))
			e.wantError(rec, 400, "invalid_request")
			if strings.Contains(rec.Body.String(), "u:p@") || strings.Contains(rec.Body.String(), "2026-02-30") {
				t.Errorf("message repeats a value: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 || len(r.Changes.ListeningStats) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	// Limits are inclusive.
	ok := map[string]syncItem{
		"first day":           statWith(base, "day", "2000-01-01"),
		"last day":            statWith(base, "day", "9999-12-31"),
		"leap day":            statWith(base, "day", "2024-02-29"),
		"century leap day":    statWith(base, "day", "2000-02-29"),
		"zero counters":       statWith(base, "listened_ms", 0, "speed_saved_ms", 0, "skip_saved_ms", 0),
		"2^53-1 counters":     statWith(base, "listened_ms", max, "speed_saved_ms", max, "skip_saved_ms", max),
		"2048 byte feed":      statWith(base, "feed_url", "https://f.example/"+long(2048-19)),
		"64 character device": statWith(base, "device_id", strings.Repeat("é", 64)),
		"token in the query":  statWith(base, "feed_url", "https://f.example/rss?token=abc"),
		"format character":    statWith(base, "feed_url", "https://example.com/a\u200cb"),
	}
	for name, it := range ok {
		t.Run("accepted: "+name, func(t *testing.T) {
			if rec := e.syncCall(tok, req(nil, map[string]any{"listening_stats": []syncItem{it}})); rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestListeningStatsCounterBoundaryIsExact(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	body := func(n string) string {
		return `{"changes":{"listening_stats":[{"day":"2026-11-24","feed_url":"https://f.example/rss","device_id":"d","listened_ms":` + n + `,"speed_saved_ms":0,"skip_saved_ms":0,"updated_at":1}]}}`
	}
	for _, n := range []string{"9007199254740992", "9007199254740993", "9223372036854775807", "9223372036854775808", "1e3", "1.0"} {
		e.wantError(e.syncCall(tok, body(n)), 400, "invalid_request")
	}
	if r := e.syncOK(tok, body("9007199254740991")); len(r.Changes.ListeningStats) != 1 || r.Changes.ListeningStats[0]["listened_ms"] != float64(9007199254740991) {
		t.Errorf("max counter: %+v", r.Changes.ListeningStats)
	}
}

func TestListeningStatsItemsCountTowardTheRequestLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	mk := func(n int) []syncItem {
		var its []syncItem
		for i := 0; i < n; i++ {
			its = append(its, stat(feed, fmt.Sprintf("2026-11-24"), fmt.Sprint("dev", i), 1, nowMS))
		}
		return its
	}
	if rec := e.syncCall(tok, req(nil, map[string]any{"listening_stats": mk(1001)})); rec.Code != 400 {
		t.Errorf("1001 items = %d, want 400", rec.Code)
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("applied: %+v", r)
	}
	if rec := e.syncCall(tok, req(nil, map[string]any{"listening_stats": mk(999), "history": []syncItem{hist(feed, "g", 1, nowMS, "d")}})); rec.Code != 200 {
		t.Errorf("1000 items = %d %s", rec.Code, rec.Body)
	}
	e2 := newEnv(t)
	tok2 := e2.signIn("a@example.com", "d").AccessToken
	if rec := e2.syncCall(tok2, req(nil, map[string]any{"listening_stats": mk(1000), "history": []syncItem{hist(feed, "g", 1, nowMS, "d")}})); rec.Code != 400 {
		t.Errorf("1001 items with history = %d, want 400", rec.Code)
	}
	if rec := e2.syncCall(tok2, req(nil, map[string]any{"listening_stats": mk(1000), "queue": syncItem{"items": []syncItem{}, "updated_at": nowMS, "device_id": "d"}})); rec.Code != 400 {
		t.Errorf("1001 items with the queue = %d, want 400", rec.Code)
	}
}

func TestListeningStatsAppliedAfterHistoryInRequestOrder(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, map[string]any{
		"listening_stats": []syncItem{stat(feed, "2026-11-24", "d", 1, nowMS)},
		"history":         []syncItem{hist(feed, "g", 1, nowMS, "d")},
		"subscriptions":   []syncItem{sub(feed, "t", nowMS, "d")},
	}))
	if r.Cursor != "3" || r.Changes.History[0]["guid"] != "g" || r.Changes.Subscriptions[0]["feed_url"] != feed {
		t.Fatalf("%+v", r)
	}
	// Seq order: subscription 1, history 2, listening stat 3.
	rec := e.syncCall(tok, req("2", nil))
	if !strings.Contains(rec.Body.String(), `"listening_stats":[{"day":"2026-11-24"`) || strings.Contains(rec.Body.String(), `"history":[{`) {
		t.Errorf("pull after 2: %s", rec.Body)
	}
}

func TestListeningStatsGoWithTheAccount(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("listening_stats", stat(feed, "2026-11-24", "d", 100, nowMS))))
	if rec := e.call("DELETE", "/v1/account", nil, bearer(tok)); rec.Code != 204 {
		t.Fatal(rec.Code)
	}
	tok2 := e.signIn("a@example.com", "d").AccessToken
	if r := e.syncOK(tok2, req(nil, nil)); r.Cursor != "0" || len(r.Changes.ListeningStats) != 0 {
		t.Errorf("re-created account: %+v", r)
	}
}

func TestListeningStatsKeyMatchesExactlyAndNullsAreHandled(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.syncCall(tok, `{"changes":{"listening_stats":null}}`), 400, "invalid_request")
	item := `{"day":"2026-11-24","DAY":"2026-01-01","feed_url":"https://f.example/rss","device_id":"d","listened_ms":5,"speed_saved_ms":6,"skip_saved_ms":7,"updated_at":1,"future":1}`
	r := e.syncOK(tok, `{"changes":{"LISTENING_STATS":null,"listening_stats":[`+item+`]}}`)
	if len(r.Changes.ListeningStats) != 1 || r.Changes.ListeningStats[0]["day"] != "2026-11-24" {
		t.Errorf("listening_stats = %v", r.Changes.ListeningStats)
	}
}

func TestListeningStatsClampsUpdatedAt(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, changes("listening_stats", stat(feed, "2026-11-24", "d", 1, nowMS+10*60*1000))))
	if got := r.Changes.ListeningStats[0]["updated_at"]; got != float64(nowMS) {
		t.Errorf("updated_at = %v, want clamped to %d", got, nowMS)
	}
}

func TestListeningStatsDoNotChangeOtherKinds(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	// An item of another kind that is not valid for listening stats stays valid for its kind.
	nbsp := "https://example.com/a\u00a0b"
	r := e.syncOK(tok, req(nil, changes("subscriptions", sub(nbsp, "t", nowMS, "d"))))
	if len(r.Changes.Subscriptions) != 1 || len(r.Changes.ListeningStats) != 0 {
		t.Fatalf("%+v", r)
	}
	// Old clients that never send the key still get it, empty.
	rec := e.syncCall(tok, req(nil, nil))
	if !strings.Contains(rec.Body.String(), `"history":[],"listening_stats":[],"episode_archive":[],"smart_list":[],"bookmark":[],"folder":[],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`) {
		t.Errorf("response lacks the empty list: %s", rec.Body)
	}
}
