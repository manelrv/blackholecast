package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

const bmID = "5d1c0a7e-9b3f-4e21-8c64-7a2f1d9e0b35"
const bmID2 = "c1a2b3d4-0000-4000-8000-000000000002"

func bookmark(id, url, guid string, pos int64, note string, created int64, removed bool, at int64, dev string) syncItem {
	return syncItem{"id": id, "feed_url": url, "guid": guid, "position_ms": pos, "note": note, "created_at": created, "removed": removed, "updated_at": at, "device_id": dev}
}

func bmBase() syncItem {
	return bookmark(bmID, feed, "ep1", 61000, "good point", nowMS-5000, false, nowMS, "d")
}

func TestBookmarkRoundTrips(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	r := e.syncOK(phone, req(nil, changes("bookmark",
		bookmark(bmID, feed, "ep1", 61000, "line one\nline two — café 🎧", nowMS-5000, false, nowMS, "phone"),
		bookmark(bmID2, feed, "ep1", 0, "", nowMS-4000, false, nowMS, "phone"))))
	if r.Cursor != "2" || r.More || len(r.Changes.Bookmark) != 2 {
		t.Fatalf("cursor %q more %v, %v", r.Cursor, r.More, r.Changes.Bookmark)
	}
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"bookmark":[{"id":%q,"feed_url":%q,"guid":"ep1","position_ms":61000,"note":"line one\nline two — café 🎧","created_at":%d,"removed":false,"updated_at":%d,"device_id":"phone"},`+
		`{"id":%q,"feed_url":%q,"guid":"ep1","position_ms":0,"note":"","created_at":%d,"removed":false,"updated_at":%d,"device_id":"phone"}],"folder":[],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`,
		bmID, feed, nowMS-5000, nowMS, bmID2, feed, nowMS-4000, nowMS)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %d %s\nwant it to contain %s", rec.Code, rec.Body, want)
	}
	// Several bookmarks of one episode and one position are separate items (the key is the id).
	if all := e.syncOK(tablet, req(nil, nil)); len(all.Changes.Bookmark) != 2 {
		t.Errorf("full pull: %+v", all.Changes.Bookmark)
	}
}

func TestBookmarkLastWriterWins(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("bookmark", bookmark(bmID, feed, "ep1", 10, "first", nowMS, false, nowMS, "b"))))
	for _, it := range []syncItem{
		bookmark(bmID, feed, "ep1", 99, "x", nowMS, false, nowMS-1, "z"),
		bookmark(bmID, feed, "ep1", 99, "x", nowMS, false, nowMS, "b"),
		bookmark(bmID, feed, "ep1", 99, "x", nowMS, false, nowMS, "A"),
	} {
		r := e.syncOK(tok, req(nil, changes("bookmark", it)))
		if r.Cursor != "1" || len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["note"] != "first" {
			t.Fatalf("loser %v: %+v", it, r)
		}
	}
	r := e.syncOK(tok, req("1", changes("bookmark", bookmark(bmID, feed, "ep1", 20, "second", nowMS, false, nowMS, "c"))))
	if r.Cursor != "2" || len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["note"] != "second" || r.Changes.Bookmark[0]["device_id"] != "c" || r.Changes.Bookmark[0]["position_ms"] != float64(20) {
		t.Fatalf("greater device id: %+v", r)
	}
	r = e.syncOK(tok, req("2", changes("bookmark", bookmark(bmID, feed, "ep1", 30, "", nowMS, false, nowMS+1, "a"))))
	if r.Cursor != "3" || r.Changes.Bookmark[0]["note"] != "" || r.Changes.Bookmark[0]["position_ms"] != float64(30) {
		t.Fatalf("newer (note cleared): %+v", r)
	}
}

func TestBookmarkTombstone(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, changes("bookmark", bookmark(bmID, feed, "ep1", 5, "n", nowMS, false, nowMS, "phone"))))
	r := e.syncOK(tablet, req("1", changes("bookmark", bookmark(bmID, feed, "ep1", 5, "n", nowMS, true, nowMS+1, "tablet"))))
	if r.Cursor != "2" || len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["removed"] != true {
		t.Fatalf("tombstone: %+v", r)
	}
	r = e.syncOK(phone, req("2", changes("bookmark", bookmark(bmID, feed, "ep1", 5, "edited", nowMS, false, nowMS, "phone"))))
	if r.Cursor != "2" || len(r.Changes.Bookmark) != 0 {
		t.Fatalf("older edit applied: %+v", r)
	}
	if all := e.syncOK(phone, req(nil, nil)); len(all.Changes.Bookmark) != 1 || all.Changes.Bookmark[0]["removed"] != true {
		t.Fatalf("full pull: %+v", all.Changes.Bookmark)
	}
}

// Bookmarks do not share records with the episode state, history or archive of the same episode.
func TestBookmarkIsIndependentOfTheEpisodeKinds(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("episode_states", ep(feed, "ep1", 777, nowMS, "d"))))
	r := e.syncOK(tok, req("1", changes("bookmark", bookmark(bmID, feed, "ep1", 5, "n", nowMS, false, nowMS+10, "d"))))
	if r.Cursor != "2" || len(r.Changes.EpisodeStates) != 0 || len(r.Changes.Bookmark) != 1 {
		t.Fatalf("bookmark: %+v", r)
	}
	if all := e.syncOK(tok, req(nil, nil)); all.Changes.EpisodeStates[0]["position_ms"] != float64(777) {
		t.Errorf("episode state changed: %+v", all.Changes.EpisodeStates)
	}
}

func TestBookmarkCreatedAtAndUpdatedAtAreClamped(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	far := nowMS + 3_600_000
	r := e.syncOK(tok, req(nil, changes("bookmark", bookmark(bmID, feed, "ep1", 1, "", far, false, far, "d"))))
	if len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["created_at"] != float64(nowMS+120_000) || r.Changes.Bookmark[0]["updated_at"] != float64(nowMS) {
		t.Fatalf("clamp: %+v", r.Changes.Bookmark)
	}
	// Exactly at the limit stays.
	r = e.syncOK(tok, req("1", changes("bookmark", bookmark(bmID2, feed, "ep1", 1, "", nowMS+120_000, false, nowMS+120_000, "d"))))
	if len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["created_at"] != float64(nowMS+120_000) || r.Changes.Bookmark[0]["updated_at"] != float64(nowMS+120_000) {
		t.Fatalf("at the limit: %+v", r.Changes.Bookmark)
	}
}

func TestBookmarkRejectsInvalidItemsAndAppliesNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	good := sub("https://good.example/rss", "good", nowMS, "d")
	base := bmBase()
	without := func(field string) syncItem {
		c := syncItem{}
		for k, v := range base {
			if k != field {
				c[k] = v
			}
		}
		return c
	}
	with := func(kv ...any) syncItem { return histWith(base, kv...) }
	long := func(n int) string { return strings.Repeat("a", n) }
	bad := map[string]syncItem{
		"missing id":         without("id"),
		"missing feed_url":   without("feed_url"),
		"missing guid":       without("guid"),
		"missing position":   without("position_ms"),
		"missing note":       without("note"),
		"missing created_at": without("created_at"),
		"missing removed":    without("removed"),
		"missing updated_at": without("updated_at"),
		"missing device_id":  without("device_id"),
		"null note":          with("note", nil),
		"number note":        with("note", 5),
		"null id":            with("id", nil),
		"null position":      with("position_ms", nil),
		"number removed":     with("removed", 1),

		"id not a uuid":      with("id", "not-a-uuid"),
		"id upper case":      with("id", strings.ToUpper(bmID)),
		"id without hyphens": with("id", strings.ReplaceAll(bmID, "-", "")),
		"id braces":          with("id", "{"+bmID+"}"),
		"id urn":             with("id", "urn:uuid:"+bmID),
		"id empty":           with("id", ""),
		"id trailing space":  with("id", bmID+" "),
		"id non hex":         with("id", "5d1c0a7e-9b3f-4e21-8c64-7a2f1d9e0b3g"),

		"feed credentials":   with("feed_url", "https://u:p@f.example/rss"),
		"feed not http":      with("feed_url", "ftp://f.example/rss"),
		"feed no host":       with("feed_url", "https:///rss"),
		"feed empty":         with("feed_url", ""),
		"feed ascii space":   with("feed_url", "https://f.example/a b"),
		"feed too long":      with("feed_url", "https://f.example/"+long(2040)),
		"guid empty":         with("guid", ""),
		"guid null":          with("guid", nil),
		"guid too long":      with("guid", long(1025)),
		"guid NUL":           with("guid", "a\u0000b"),
		"feed and guid 2501": with("feed_url", "https://f.example/"+long(2048-len("https://f.example/")), "guid", long(453)),

		"negative position":     with("position_ms", -1),
		"fractional position":   with("position_ms", 1.5),
		"position string":       with("position_ms", "5"),
		"position over 2^53-1":  with("position_ms", int64(1)<<53),
		"negative created_at":   with("created_at", -1),
		"fractional created_at": with("created_at", 1.5),
		"negative updated_at":   with("updated_at", -1),
		"empty device":          with("device_id", ""),
		"device too long":       with("device_id", long(65)),
		"note 1001 characters":  with("note", strings.Repeat("é", 1001)),
		"note 1001 ascii":       with("note", long(1001)),
		"note NUL":              with("note", "a\u0000b"),
		"note bell":             with("note", "a\u0007b"),
		"note escape":           with("note", "a\u001bb"),
		"note unit separator":   with("note", "a\u001fb"),
		"note DEL":              with("note", "a\u007fb"),
		"note C1 control":       with("note", "a\u0085b"),
	}
	for name, it := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"subscriptions": []syncItem{good}, "bookmark": []syncItem{it}}))
			e.wantError(rec, 400, "invalid_request")
			if strings.Contains(rec.Body.String(), "u:p@") || strings.Contains(rec.Body.String(), "good point") {
				t.Errorf("message repeats a value: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 || len(r.Changes.Bookmark) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	ok := map[string]syncItem{
		"empty note":             with("note", ""),
		"note 1000 characters":   with("note", strings.Repeat("é", 1000)),
		"note 1000 emoji":        with("note", strings.Repeat("🎧", 1000)),
		"note with line feed":    with("note", "a\nb"),
		"note with CRLF and tab": with("note", "a\r\n\tb"),
		"note with only spaces":  with("note", "   "),
		"position 0":             with("position_ms", 0),
		"position 2^53-1":        with("position_ms", int64(1)<<53-1),
		"created_at 0":           with("created_at", 0),
		"removed true":           with("removed", true),
		"zero updated_at":        with("updated_at", 0),
		"64 char device":         with("device_id", strings.Repeat("é", 64)),
		"url token in query":     with("feed_url", "https://f.example/rss?token=abc"),
		"guid 1024 bytes":        with("guid", long(1024)),
		"feed and guid 2500":     with("feed_url", "https://f.example/"+long(2048-len("https://f.example/")), "guid", long(452)),
		"id of another bookmark": with("id", bmID2),
	}
	for name, it := range ok {
		t.Run("accepted: "+name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"bookmark": []syncItem{it}}))
			if rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
}

// The note of 1000 characters is counted in characters, not bytes: 1000 emoji
// are 4000 bytes and fit, and the body of a request stays under its limit.
func TestBookmarkNoteKeepsItsTextExactly(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	note := " leading\r\n\ttabs, trailing  \n" + strings.Repeat("🎧", 900)
	e.syncOK(tok, req(nil, changes("bookmark", bookmark(bmID, feed, "ep1", 1, note, 1, false, 1, "d"))))
	r := e.syncOK(tok, req(nil, nil))
	if len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["note"] != note {
		t.Errorf("note = %q, want %q", r.Changes.Bookmark[0]["note"], note)
	}
}

func TestBookmarkKeysMatchExactly(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	// A case variant never overwrites the real field; an unknown key is ignored.
	body := fmt.Sprintf(`{"changes":{"bookmark":[{"id":%q,"feed_url":%q,"guid":"g","position_ms":5,"NOTE":"shadow","note":"real","created_at":1,"removed":false,"updated_at":1,"device_id":"d","future":1}]}}`, bmID, feed)
	r := e.syncOK(tok, body)
	if len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["note"] != "real" {
		t.Errorf("bookmark = %v", r.Changes.Bookmark)
	}
	// Only upper-case keys: the required fields are missing.
	e.wantError(e.syncCall(tok, `{"changes":{"bookmark":[{"ID":"`+bmID+`","FEED_URL":"https://f.example/rss","GUID":"g","POSITION_MS":5,"NOTE":"","CREATED_AT":1,"REMOVED":false,"UPDATED_AT":1,"DEVICE_ID":"d"}]}}`), 400, "invalid_request")
	e.wantError(e.syncCall(tok, `{"changes":{"bookmark":null}}`), 400, "invalid_request")
	e.wantError(e.syncCall(tok, `{"changes":{"bookmark":[null]}}`), 400, "invalid_request")
}

func TestBookmarksCountTowardTheItemLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	items := func(n int) []syncItem {
		out := make([]syncItem, n)
		for i := range out {
			out[i] = bookmark(fmt.Sprintf("00000000-0000-4000-8000-%012d", i), feed, "g", 0, "", 1, false, 1, "d")
		}
		return out
	}
	e.wantError(e.syncCall(tok, req(nil, changes("bookmark", items(1001)...))), 400, "invalid_request")
	if rec := e.syncCall(tok, req(nil, changes("bookmark", items(1000)...))); rec.Code != 200 {
		t.Fatalf("1000 bookmarks = %d %s", rec.Code, rec.Body)
	}
	// One more item of another kind next to 1000 bookmarks is over the limit too.
	e.wantError(e.syncCall(tok, req(nil, map[string]any{"bookmark": items(1000), "subscriptions": []syncItem{sub(feed, "t", 1, "d")}})), 400, "invalid_request")
}

func TestBookmarkOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	note := "línea\nsegunda " + strings.Repeat("🎧", 986) // 1000 characters, over 3900 bytes
	e.syncOK(phone, req(nil, changes("bookmark", bookmark(bmID, feed, "ep1", 61000, note, nowMS-5000, false, nowMS, "phone"))))
	r := e.syncOK(tablet, req(nil, nil))
	if len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["note"] != note || r.Changes.Bookmark[0]["created_at"] != float64(nowMS-5000) {
		t.Fatalf("pull: %+v", r.Changes.Bookmark)
	}
	// A newer tombstone wins; an older edit loses.
	r = e.syncOK(tablet, req("1", changes("bookmark", bookmark(bmID, feed, "ep1", 61000, note, nowMS-5000, true, nowMS+1, "tablet"))))
	if r.Cursor != "2" || len(r.Changes.Bookmark) != 1 || r.Changes.Bookmark[0]["removed"] != true {
		t.Fatalf("tombstone: %+v", r)
	}
	r = e.syncOK(phone, req("2", changes("bookmark", bookmark(bmID, feed, "ep1", 1, "old", nowMS, false, nowMS, "phone"))))
	if r.Cursor != "2" || len(r.Changes.Bookmark) != 0 {
		t.Fatalf("older edit applied: %+v", r)
	}
	// The largest position and the empty note round trip through bigint and text.
	r = e.syncOK(phone, req("2", changes("bookmark", bookmark(bmID2, feed, "ep1", int64(1)<<53-1, "", 0, false, nowMS, "phone"))))
	if r.Cursor != "3" || r.Changes.Bookmark[0]["position_ms"] != float64(int64(1)<<53-1) || r.Changes.Bookmark[0]["note"] != "" {
		t.Fatalf("limits: %+v", r)
	}
}
