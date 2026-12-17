package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

func archive(url, guid string, archived bool, at int64, dev string) syncItem {
	return syncItem{"feed_url": url, "guid": guid, "archived": archived, "updated_at": at, "device_id": dev}
}

func archiveWith(it syncItem, kv ...any) syncItem { return histWith(it, kv...) }

func TestEpisodeArchiveRoundTrips(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	r := e.syncOK(phone, req(nil, changes("episode_archive",
		archive(feed, "yes", true, nowMS, "phone"), archive(feed, "no", false, nowMS, "phone"))))
	if r.Cursor != "2" || r.More || len(r.Changes.EpisodeArchive) != 2 {
		t.Fatalf("cursor %q more %v, %v", r.Cursor, r.More, r.Changes.EpisodeArchive)
	}
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"episode_archive":[{"feed_url":%q,"guid":"yes","archived":true,"updated_at":%d,"device_id":"phone"},{"feed_url":%q,"guid":"no","archived":false,"updated_at":%d,"device_id":"phone"}],"smart_list":[],"bookmark":[],"folder":[],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`, feed, nowMS, feed, nowMS)
	if !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %s\nwant it to contain %s", rec.Body, want)
	}
}

func TestEpisodeArchiveLastWriterWins(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("episode_archive", archive(feed, "g", true, nowMS, "b"))))
	// Older, equal and same-time-smaller-device items lose and get the winner back.
	for _, it := range []syncItem{archive(feed, "g", false, nowMS-1, "z"), archive(feed, "g", false, nowMS, "b"), archive(feed, "g", false, nowMS, "A")} {
		r := e.syncOK(tok, req(nil, changes("episode_archive", it)))
		if r.Cursor != "1" || len(r.Changes.EpisodeArchive) != 1 || r.Changes.EpisodeArchive[0]["archived"] != true {
			t.Fatalf("loser %v: %+v", it, r)
		}
	}
	r := e.syncOK(tok, req("1", changes("episode_archive", archive(feed, "g", false, nowMS, "c"))))
	if r.Cursor != "2" || len(r.Changes.EpisodeArchive) != 1 || r.Changes.EpisodeArchive[0]["archived"] != false || r.Changes.EpisodeArchive[0]["device_id"] != "c" {
		t.Fatalf("greater device id: %+v", r)
	}
	r = e.syncOK(tok, req("2", changes("episode_archive", archive(feed, "g", true, nowMS+1, "a"))))
	if r.Cursor != "3" || r.Changes.EpisodeArchive[0]["archived"] != true {
		t.Fatalf("newer: %+v", r)
	}
}

// Archiving and playing are independent facts: neither writes the other kind.
func TestEpisodeArchiveAndEpisodeStateAreIndependent(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, changes("episode_states", ep(feed, "g", 777, nowMS, "phone"))))
	r := e.syncOK(tablet, req("1", changes("episode_archive", archive(feed, "g", true, nowMS+10, "tablet"))))
	if r.Cursor != "2" || len(r.Changes.EpisodeStates) != 0 || len(r.Changes.EpisodeArchive) != 1 {
		t.Fatalf("archive: %+v", r)
	}
	// An older state from another device still merges by its own stamp and leaves the archive.
	r = e.syncOK(phone, req("2", changes("episode_states", ep(feed, "g", 900, nowMS+20, "phone"))))
	if r.Cursor != "3" || len(r.Changes.EpisodeArchive) != 0 || len(r.Changes.EpisodeStates) != 1 {
		t.Fatalf("state: %+v", r)
	}
	if all := e.syncOK(tablet, req(nil, nil)); all.Changes.EpisodeArchive[0]["archived"] != true || all.Changes.EpisodeStates[0]["position_ms"] != float64(900) {
		t.Errorf("full pull: %+v", all.Changes)
	}
}

func TestEpisodeArchiveRejectsInvalidItemsAndAppliesNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	good := sub("https://good.example/rss", "good", nowMS, "d")
	base := archive(feed, "g", true, nowMS, "d")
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
		"missing archived":         without("archived"),
		"missing updated_at":       without("updated_at"),
		"missing device_id":        without("device_id"),
		"null archived":            archiveWith(base, "archived", nil),
		"string archived":          archiveWith(base, "archived", "true"),
		"number archived":          archiveWith(base, "archived", 1),
		"null guid":                archiveWith(base, "guid", nil),
		"empty guid":               archiveWith(base, "guid", ""),
		"guid too long":            archiveWith(base, "guid", long(1025)),
		"guid NUL":                 archiveWith(base, "guid", "a\u0000b"),
		"feed credentials":         archiveWith(base, "feed_url", "https://u:p@f.example/rss"),
		"feed not http":            archiveWith(base, "feed_url", "ftp://f.example/rss"),
		"feed no host":             archiveWith(base, "feed_url", "https:///rss"),
		"feed empty":               archiveWith(base, "feed_url", ""),
		"feed too long":            archiveWith(base, "feed_url", "https://f.example/"+long(2040)),
		"feed ASCII space":         archiveWith(base, "feed_url", "https://f.example/a b"),
		"key over 2500 bytes":      archiveWith(base, "feed_url", "https://f.example/"+long(2048-18), "guid", long(2500-2048+1)),
		"empty device":             archiveWith(base, "device_id", ""),
		"device too long":          archiveWith(base, "device_id", long(65)),
		"device control":           archiveWith(base, "device_id", "a\nb"),
		"negative updated_at":      archiveWith(base, "updated_at", -1),
		"fractional updated_at":    archiveWith(base, "updated_at", 1.5),
		"upper-case key is no key": {"FEED_URL": feed, "GUID": "g", "ARCHIVED": true},
	}
	for name, it := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"subscriptions": []syncItem{good}, "episode_archive": []syncItem{it}}))
			e.wantError(rec, 400, "invalid_request")
			if strings.Contains(rec.Body.String(), "u:p@") {
				t.Errorf("message repeats a value: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 || len(r.Changes.EpisodeArchive) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	ok := map[string]syncItem{
		"archived false":     archiveWith(base, "archived", false),
		"1024 byte guid":     archiveWith(base, "guid", long(1024)),
		"2500 byte key":      archiveWith(base, "feed_url", "https://f.example/"+long(2048-18), "guid", long(2500-2048)),
		"64 char device":     archiveWith(base, "device_id", strings.Repeat("é", 64)),
		"token in the query": archiveWith(base, "feed_url", "https://f.example/rss?token=abc"),
		"zero updated_at":    archiveWith(base, "updated_at", 0),
	}
	for name, it := range ok {
		t.Run("accepted: "+name, func(t *testing.T) {
			if rec := e.syncCall(tok, req(nil, map[string]any{"episode_archive": []syncItem{it}})); rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestEpisodeArchiveFeedURLFollowsTheEpisodeStateRule(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	// Unlike history, a Unicode space is not refused (the episode state rule).
	nbsp := "https://example.com/a b"
	r := e.syncOK(tok, req(nil, changes("episode_archive", archive(nbsp, "g", true, nowMS, "d"))))
	if len(r.Changes.EpisodeArchive) != 1 {
		t.Fatalf("%+v", r)
	}
}

func TestEpisodeArchiveItemsCountTowardTheRequestLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	mk := func(n int) []syncItem {
		var its []syncItem
		for i := 0; i < n; i++ {
			its = append(its, archive(feed, fmt.Sprint("g", i), true, nowMS, "d"))
		}
		return its
	}
	if rec := e.syncCall(tok, req(nil, map[string]any{"episode_archive": mk(1001)})); rec.Code != 400 {
		t.Errorf("1001 items = %d, want 400", rec.Code)
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("applied: %+v", r)
	}
	if rec := e.syncCall(tok, req(nil, map[string]any{"episode_archive": mk(999), "listening_stats": []syncItem{stat(feed, "2026-11-24", "d", 1, nowMS)}})); rec.Code != 200 {
		t.Errorf("1000 items = %d %s", rec.Code, rec.Body)
	}
	e2 := newEnv(t)
	tok2 := e2.signIn("a@example.com", "d").AccessToken
	if rec := e2.syncCall(tok2, req(nil, map[string]any{"episode_archive": mk(1000), "listening_stats": []syncItem{stat(feed, "2026-11-24", "d", 1, nowMS)}})); rec.Code != 400 {
		t.Errorf("1001 items with listening stats = %d, want 400", rec.Code)
	}
	if rec := e2.syncCall(tok2, req(nil, map[string]any{"episode_archive": mk(1000), "queue": syncItem{"items": []syncItem{}, "updated_at": nowMS, "device_id": "d"}})); rec.Code != 400 {
		t.Errorf("1001 items with the queue = %d, want 400", rec.Code)
	}
}

func TestEpisodeArchiveAppliedAfterListeningStatsInRequestOrder(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, map[string]any{
		"episode_archive": []syncItem{archive(feed, "g", true, nowMS, "d")},
		"listening_stats": []syncItem{stat(feed, "2026-11-24", "d", 1, nowMS)},
		"subscriptions":   []syncItem{sub(feed, "t", nowMS, "d")},
	}))
	if r.Cursor != "3" || r.Changes.ListeningStats[0]["day"] != "2026-11-24" || r.Changes.EpisodeArchive[0]["guid"] != "g" {
		t.Fatalf("%+v", r)
	}
	// Seq order: subscription 1, listening stat 2, episode archive 3.
	rec := e.syncCall(tok, req("2", nil))
	if !strings.Contains(rec.Body.String(), `"episode_archive":[{"feed_url"`) || strings.Contains(rec.Body.String(), `"listening_stats":[{`) {
		t.Errorf("pull after 2: %s", rec.Body)
	}
}

func TestEpisodeArchiveGoesWithTheAccount(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("episode_archive", archive(feed, "g", true, nowMS, "d"))))
	if rec := e.call("DELETE", "/v1/account", nil, bearer(tok)); rec.Code != 204 {
		t.Fatal(rec.Code)
	}
	tok2 := e.signIn("a@example.com", "d").AccessToken
	if r := e.syncOK(tok2, req(nil, nil)); r.Cursor != "0" || len(r.Changes.EpisodeArchive) != 0 {
		t.Errorf("re-created account: %+v", r)
	}
}

func TestEpisodeArchiveKeysMatchExactlyAndNullsAreHandled(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.syncCall(tok, `{"changes":{"episode_archive":null}}`), 400, "invalid_request")
	item := fmt.Sprintf(`{"feed_url":%q,"FEED_URL":"x","guid":"g","archived":true,"ARCHIVED":false,"updated_at":1,"device_id":"d","future":1}`, feed)
	r := e.syncOK(tok, `{"changes":{"EPISODE_ARCHIVE":null,"episode_archive":[`+item+`]}}`)
	if len(r.Changes.EpisodeArchive) != 1 || r.Changes.EpisodeArchive[0]["archived"] != true || r.Changes.EpisodeArchive[0]["feed_url"] != feed {
		t.Errorf("episode_archive = %v", r.Changes.EpisodeArchive)
	}
}

func TestEpisodeArchiveClampsUpdatedAt(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, changes("episode_archive", archive(feed, "g", true, nowMS+10*60*1000, "d"))))
	if got := r.Changes.EpisodeArchive[0]["updated_at"]; got != float64(nowMS) {
		t.Errorf("updated_at = %v, want clamped to %d", got, nowMS)
	}
}

// #40 added `archived` to episode_state and it was removed again: the key is
// now unknown there, so it is ignored and never stored or returned.
func TestEpisodeStateIgnoresAnArchivedKey(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	for i, extra := range []string{`,"archived":true`, `,"archived":null`, `,"archived":"yes"`} {
		item := fmt.Sprintf(`{"feed_url":%q,"guid":"g%d","position_ms":10,"played":false,"played_at":null,"updated_at":%d,"device_id":"d"%s}`, feed, i, nowMS, extra)
		e.syncOK(tok, `{"changes":{"episode_states":[`+item+`]}}`)
	}
	rec := e.syncCall(tok, req(nil, nil))
	r := e.syncOK(tok, req(nil, nil))
	if len(r.Changes.EpisodeStates) != 3 || len(r.Changes.EpisodeArchive) != 0 || r.Cursor != "3" {
		t.Fatalf("%+v", r)
	}
	if strings.Contains(rec.Body.String(), `"archived"`) {
		t.Errorf("episode state response carries archived: %s", rec.Body)
	}
}

func TestEpisodeArchiveDoesNotChangeOtherKinds(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, map[string]any{
		"subscriptions":  []syncItem{sub(feed, "t", nowMS, "d")},
		"episode_states": []syncItem{ep(feed, "g", 5, nowMS, "d")},
	}))
	if r.Cursor != "2" || len(r.Changes.Subscriptions) != 1 || len(r.Changes.EpisodeStates) != 1 || len(r.Changes.EpisodeArchive) != 0 {
		t.Fatalf("%+v", r)
	}
	// Clients that never send the key still get it, empty.
	rec := e.syncCall(tok, req(nil, nil))
	if !strings.Contains(rec.Body.String(), `"listening_stats":[],"episode_archive":[],"smart_list":[],"bookmark":[],"folder":[],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`) {
		t.Errorf("response lacks the empty list: %s", rec.Body)
	}
}
