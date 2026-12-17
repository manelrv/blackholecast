package httpapi_test

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

const foID = "8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64"
const foID2 = "c1a2b3d4-0000-4000-8000-000000000002"

func folder(id, name, colour, icon string, pos int64, removed bool, at int64, dev string) syncItem {
	return syncItem{"id": id, "name": name, "colour": colour, "icon": icon, "position": pos, "removed": removed, "updated_at": at, "device_id": dev}
}

func foBase() syncItem { return folder(foID, "News", "sky", "news", 0, false, nowMS, "d") }

func podcastFolder(url string, folderID any, at int64, dev string) syncItem {
	return syncItem{"feed_url": url, "folder_id": folderID, "updated_at": at, "device_id": dev}
}

func TestFolderRoundTripsWithItsExactWireShape(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	r := e.syncOK(phone, req(nil, changes("folder",
		folder(foID, "Noticias — café 🎧", "violet", "comedy", 7, false, nowMS, "phone"),
		folder(foID2, "Old", "mist", "folder", 0, true, nowMS, "phone"))))
	if r.Cursor != "2" || r.More || len(r.Changes.Folder) != 2 {
		t.Fatalf("cursor %q more %v, %v", r.Cursor, r.More, r.Changes.Folder)
	}
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"folder":[{"id":%q,"name":"Noticias — café 🎧","colour":"violet","icon":"comedy","position":7,"removed":false,"updated_at":%d,"device_id":"phone"},`+
		`{"id":%q,"name":"Old","colour":"mist","icon":"folder","position":0,"removed":true,"updated_at":%d,"device_id":"phone"}],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`+"\n", foID, nowMS, foID2, nowMS)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %d %s\nwant it to contain %s", rec.Code, rec.Body, want)
	}
}

func TestPodcastFolderRoundTripsWithItsExactWireShape(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	other := "https://other.example/rss"
	// An omitted folder_id is the same as null; a folder that does not exist is stored as sent.
	r := e.syncOK(phone, req(nil, changes("podcast_folder",
		podcastFolder(feed, foID, nowMS, "phone"),
		podcastFolder(other, nil, nowMS, "phone"),
		syncItem{"feed_url": "https://third.example/rss", "updated_at": nowMS, "device_id": "phone"})))
	if r.Cursor != "3" || len(r.Changes.PodcastFolder) != 3 {
		t.Fatalf("%+v", r)
	}
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"podcast_folder":[{"feed_url":%q,"folder_id":%q,"updated_at":%d,"device_id":"phone"},`+
		`{"feed_url":%q,"folder_id":null,"updated_at":%d,"device_id":"phone"},`+
		`{"feed_url":"https://third.example/rss","folder_id":null,"updated_at":%d,"device_id":"phone"}],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`+"\n", feed, foID, nowMS, other, nowMS, nowMS)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %d %s\nwant it to contain %s", rec.Code, rec.Body, want)
	}
}

func TestFolderLastWriterWinsAndTombstone(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("folder", folder(foID, "first", "sky", "news", 1, false, nowMS, "b"))))
	for _, it := range []syncItem{
		folder(foID, "x", "rose", "star", 9, false, nowMS-1, "z"),
		folder(foID, "x", "rose", "star", 9, true, nowMS, "b"),
		folder(foID, "x", "rose", "star", 9, true, nowMS, "A"),
	} {
		r := e.syncOK(tok, req(nil, changes("folder", it)))
		if r.Cursor != "1" || len(r.Changes.Folder) != 1 || r.Changes.Folder[0]["name"] != "first" {
			t.Fatalf("loser %v: %+v", it, r)
		}
	}
	r := e.syncOK(tok, req("1", changes("folder", folder(foID, "second", "sage", "heart", 2, true, nowMS, "c"))))
	f := r.Changes.Folder
	if r.Cursor != "2" || len(f) != 1 || f[0]["name"] != "second" || f[0]["colour"] != "sage" || f[0]["icon"] != "heart" || f[0]["position"] != float64(2) || f[0]["removed"] != true || f[0]["device_id"] != "c" {
		t.Fatalf("greater device id (a tombstone): %+v", r)
	}
	r = e.syncOK(tok, req("2", changes("folder", folder(foID, "third", "sand", "kids", 3, false, nowMS+1, "a"))))
	if r.Cursor != "3" || r.Changes.Folder[0]["removed"] != false || r.Changes.Folder[0]["name"] != "third" {
		t.Fatalf("newer resurrects: %+v", r)
	}
}

func TestPodcastFolderLastWriterWinsAndMovingNeverTouchesTheFolder(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, map[string]any{
		"folder":         []syncItem{foBase()},
		"podcast_folder": []syncItem{podcastFolder(feed, foID, nowMS, "b")},
	}))
	for _, it := range []syncItem{
		podcastFolder(feed, foID2, nowMS-1, "z"),
		podcastFolder(feed, nil, nowMS, "b"),
		podcastFolder(feed, nil, nowMS, "A"),
	} {
		r := e.syncOK(tok, req("2", changes("podcast_folder", it)))
		if r.Cursor != "2" || len(r.Changes.PodcastFolder) != 0 {
			t.Fatalf("loser %v applied: %+v", it, r)
		}
	}
	r := e.syncOK(tok, req("2", changes("podcast_folder", podcastFolder(feed, foID2, nowMS+1, "c"))))
	if r.Cursor != "3" || len(r.Changes.PodcastFolder) != 1 || r.Changes.PodcastFolder[0]["folder_id"] != foID2 || len(r.Changes.Folder) != 0 {
		t.Fatalf("move: %+v", r)
	}
	r = e.syncOK(tok, req("3", changes("podcast_folder", podcastFolder(feed, nil, nowMS+2, "c"))))
	if r.Cursor != "4" || len(r.Changes.PodcastFolder) != 1 || r.Changes.PodcastFolder[0]["folder_id"] != nil {
		t.Fatalf("loose: %+v", r)
	}
	if all := e.syncOK(tok, req(nil, nil)); len(all.Changes.Folder) != 1 || all.Changes.Folder[0]["name"] != "News" || len(all.Changes.PodcastFolder) != 1 {
		t.Fatalf("full pull: %+v", all.Changes)
	}
}

func TestFolderKindsAreAppliedAfterBookmarksInOrder(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, map[string]any{
		"podcast_folder": []syncItem{podcastFolder(feed, foID, nowMS, "d")},
		"folder":         []syncItem{foBase()},
		"bookmark":       []syncItem{bmBase()},
		"subscriptions":  []syncItem{sub(feed, "t", nowMS, "d")},
	}))
	// Seq order: subscription 1, bookmark 2, folder 3, podcast folder 4.
	if r.Cursor != "4" || r.Changes.Bookmark[0]["id"] != bmID || r.Changes.Folder[0]["id"] != foID {
		t.Fatalf("%+v", r)
	}
	body := e.syncCall(tok, req("2", nil)).Body.String()
	if !strings.Contains(body, `"bookmark":[]`) || !strings.Contains(body, `"folder":[{"id"`) || !strings.Contains(body, `"podcast_folder":[{"feed_url"`) {
		t.Errorf("pull after 2: %s", body)
	}
}

func TestFolderRejectsInvalidItemsAndAppliesNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	good := sub("https://good.example/rss", "good", nowMS, "d")
	base := foBase()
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
	bad := map[string]syncItem{
		"missing id":         without("id"),
		"missing name":       without("name"),
		"missing colour":     without("colour"),
		"missing icon":       without("icon"),
		"missing position":   without("position"),
		"missing removed":    without("removed"),
		"missing updated_at": without("updated_at"),
		"missing device_id":  without("device_id"),
		"null name":          with("name", nil),
		"null icon":          with("icon", nil),
		"null position":      with("position", nil),
		"number removed":     with("removed", 1),
		"number name":        with("name", 5),

		"id not a uuid":      with("id", "not-a-uuid"),
		"id upper case":      with("id", strings.ToUpper(foID)),
		"id without hyphens": with("id", strings.ReplaceAll(foID, "-", "")),
		"id braces":          with("id", "{"+foID+"}"),
		"id empty":           with("id", ""),
		"id trailing space":  with("id", foID+" "),

		"name empty":          with("name", ""),
		"name 41 characters":  with("name", strings.Repeat("é", 41)),
		"name 41 ascii":       with("name", strings.Repeat("a", 41)),
		"name 41 emoji":       with("name", strings.Repeat("🎧", 41)),
		"name NUL":            with("name", "a\u0000b"),
		"name line feed":      with("name", "a\nb"),
		"name tab":            with("name", "a\tb"),
		"name DEL":            with("name", "a\u007fb"),
		"name C1 control":     with("name", "a\u0085b"),
		"colour unknown":      with("colour", "amber"),
		"colour upper case":   with("colour", "Sky"),
		"colour empty":        with("colour", ""),
		"icon unknown":        with("icon", "rocket"),
		"icon upper case":     with("icon", "News"),
		"icon empty":          with("icon", ""),
		"icon trailing space": with("icon", "news "),

		"negative position":    with("position", -1),
		"fractional position":  with("position", 1.5),
		"position string":      with("position", "1"),
		"position over 2^53-1": with("position", int64(1)<<53),
		"negative updated_at":  with("updated_at", -1),
		"empty device":         with("device_id", ""),
		"device too long":      with("device_id", strings.Repeat("a", 65)),
	}
	for name, it := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"subscriptions": []syncItem{good}, "folder": []syncItem{it}}))
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); !strings.Contains(b, "changes.folder[0]") && !strings.Contains(b, "body must be a JSON object") { // a wrong JSON type is refused while decoding
				t.Errorf("message does not name the item: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 || len(r.Changes.Folder) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	for _, icon := range []string{"folder", "star", "heart", "news", "tech", "sports", "music", "kids", "learn", "comedy"} {
		if rec := e.syncCall(tok, req(nil, changes("folder", with("icon", icon)))); rec.Code != 200 {
			t.Errorf("icon %s = %d %s", icon, rec.Code, rec.Body)
		}
	}
	for _, colour := range []string{"mist", "sky", "sage", "sand", "rose", "violet"} {
		if rec := e.syncCall(tok, req(nil, changes("folder", with("colour", colour)))); rec.Code != 200 {
			t.Errorf("colour %s = %d %s", colour, rec.Code, rec.Body)
		}
	}
	ok := map[string]syncItem{
		"name 1 character":   with("name", "a"),
		"name 40 characters": with("name", strings.Repeat("é", 40)),
		"name 40 emoji":      with("name", strings.Repeat("🎧", 40)),
		"name only spaces":   with("name", " "),
		"position 0":         with("position", 0),
		"position 2^53-1":    with("position", int64(1)<<53-1),
		"removed true":       with("removed", true),
		"zero updated_at":    with("updated_at", 0),
		"64 char device":     with("device_id", strings.Repeat("é", 64)),
		"id of another":      with("id", foID2),
	}
	for name, it := range ok {
		t.Run("accepted: "+name, func(t *testing.T) {
			if rec := e.syncCall(tok, req(nil, changes("folder", it))); rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestPodcastFolderRejectsInvalidItemsAndAppliesNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	good := sub("https://good.example/rss", "good", nowMS, "d")
	base := podcastFolder(feed, foID, nowMS, "d")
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
		"missing feed_url":   without("feed_url"),
		"missing updated_at": without("updated_at"),
		"missing device_id":  without("device_id"),
		"null feed_url":      with("feed_url", nil),
		"feed credentials":   with("feed_url", "https://u:p@f.example/rss"),
		"feed not http":      with("feed_url", "ftp://f.example/rss"),
		"feed no host":       with("feed_url", "https:///rss"),
		"feed empty":         with("feed_url", ""),
		"feed ascii space":   with("feed_url", "https://f.example/a b"),
		"feed too long":      with("feed_url", "https://f.example/"+long(2040)),
		"feed NUL":           with("feed_url", "https://f.example/\u0000"),

		"folder_id not a uuid":      with("folder_id", "not-a-uuid"),
		"folder_id upper case":      with("folder_id", strings.ToUpper(foID)),
		"folder_id without hyphens": with("folder_id", strings.ReplaceAll(foID, "-", "")),
		"folder_id empty":           with("folder_id", ""),
		"folder_id number":          with("folder_id", 5),
		"folder_id trailing space":  with("folder_id", foID+" "),
		"negative updated_at":       with("updated_at", -1),
		"empty device":              with("device_id", ""),
		"device too long":           with("device_id", long(65)),
	}
	for name, it := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"subscriptions": []syncItem{good}, "podcast_folder": []syncItem{it}}))
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); (!strings.Contains(b, "changes.podcast_folder[0]") && !strings.Contains(b, "body must be a JSON object")) || strings.Contains(b, "u:p@") {
				t.Errorf("message = %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 || len(r.Changes.PodcastFolder) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	for name, it := range map[string]syncItem{
		"null folder":        with("folder_id", nil),
		"url token in query": with("feed_url", "https://f.example/rss?token=abc"),
		"feed 2048 bytes":    with("feed_url", "https://f.example/"+long(2048-len("https://f.example/"))),
		"unknown folder id":  with("folder_id", foID2),
		"zero updated_at":    with("updated_at", 0),
	} {
		t.Run("accepted: "+name, func(t *testing.T) {
			if rec := e.syncCall(tok, req(nil, changes("podcast_folder", it))); rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestFolderKeysMatchExactly(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	body := fmt.Sprintf(`{"changes":{"folder":[{"id":%q,"NAME":"shadow","name":"real","colour":"sky","icon":"news","position":0,"removed":false,"updated_at":1,"device_id":"d","future":1}],`+
		`"podcast_folder":[{"feed_url":%q,"FOLDER_ID":"zz","folder_id":%q,"updated_at":1,"device_id":"d","future":1}]}}`, foID, feed, foID)
	r := e.syncOK(tok, body)
	if len(r.Changes.Folder) != 1 || r.Changes.Folder[0]["name"] != "real" || len(r.Changes.PodcastFolder) != 1 || r.Changes.PodcastFolder[0]["folder_id"] != foID {
		t.Errorf("changes = %+v", r.Changes)
	}
	e.wantError(e.syncCall(tok, `{"changes":{"folder":[{"ID":"`+foID+`","NAME":"n","COLOUR":"sky","ICON":"news","POSITION":0,"REMOVED":false,"UPDATED_AT":1,"DEVICE_ID":"d"}]}}`), 400, "invalid_request")
	e.wantError(e.syncCall(tok, `{"changes":{"folder":null}}`), 400, "invalid_request")
	e.wantError(e.syncCall(tok, `{"changes":{"folder":[null]}}`), 400, "invalid_request")
	e.wantError(e.syncCall(tok, `{"changes":{"podcast_folder":null}}`), 400, "invalid_request")
	e.wantError(e.syncCall(tok, `{"changes":{"podcast_folder":[null]}}`), 400, "invalid_request")
	e.wantError(e.syncCall(tok, `{"changes":{"podcast_folder":[{"FEED_URL":"https://f.example/rss","UPDATED_AT":1,"DEVICE_ID":"d"}]}}`), 400, "invalid_request")
}

func TestFolderItemsCountTowardTheItemLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	folders := func(n int) []syncItem {
		out := make([]syncItem, n)
		for i := range out {
			out[i] = folder(fmt.Sprintf("00000000-0000-4000-8000-%012d", i), "n", "sky", "news", int64(i), false, 1, "d")
		}
		return out
	}
	members := func(n int) []syncItem {
		out := make([]syncItem, n)
		for i := range out {
			out[i] = podcastFolder(fmt.Sprintf("https://f%d.example/rss", i), nil, 1, "d")
		}
		return out
	}
	e.wantError(e.syncCall(tok, req(nil, changes("folder", folders(1001)...))), 400, "invalid_request")
	e.wantError(e.syncCall(tok, req(nil, changes("podcast_folder", members(1001)...))), 400, "invalid_request")
	e.wantError(e.syncCall(tok, req(nil, map[string]any{"folder": folders(500), "podcast_folder": members(501)})), 400, "invalid_request")
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("applied: %+v", r)
	}
	if rec := e.syncCall(tok, req(nil, map[string]any{"folder": folders(500), "podcast_folder": members(500)})); rec.Code != 200 {
		t.Fatalf("1000 items = %d %s", rec.Code, rec.Body)
	}
}

func TestFolderKindsAreKeyedPerUser(t *testing.T) {
	e := newEnv(t)
	a := e.signIn("a@example.com", "d").AccessToken
	b := e.signIn("b@example.com", "d").AccessToken
	e.syncOK(a, req(nil, map[string]any{"folder": []syncItem{foBase()}, "podcast_folder": []syncItem{podcastFolder(feed, foID, nowMS, "d")}}))
	r := e.syncOK(b, req(nil, map[string]any{
		"folder":         []syncItem{folder(foID, "Mine", "rose", "star", 4, false, nowMS-10, "d")},
		"podcast_folder": []syncItem{podcastFolder(feed, nil, nowMS-10, "d")},
	}))
	if r.Cursor != "2" || r.Changes.Folder[0]["name"] != "Mine" || r.Changes.PodcastFolder[0]["folder_id"] != nil {
		t.Fatalf("b = %+v", r)
	}
	if got := e.syncOK(a, req(nil, nil)); got.Changes.Folder[0]["name"] != "News" || got.Changes.PodcastFolder[0]["folder_id"] != foID {
		t.Fatalf("a = %+v", got.Changes)
	}
}

func TestFolderKindsGoWithTheAccount(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, map[string]any{"folder": []syncItem{foBase()}, "podcast_folder": []syncItem{podcastFolder(feed, foID, nowMS, "d")}}))
	if rec := e.call("DELETE", "/v1/account", nil, bearer(tok)); rec.Code != 204 {
		t.Fatal(rec.Code)
	}
	tok2 := e.signIn("a@example.com", "d").AccessToken
	if r := e.syncOK(tok2, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Folder) != 0 || len(r.Changes.PodcastFolder) != 0 {
		t.Errorf("re-created account: %+v", r)
	}
}

func TestFolderUpdatedAtIsClamped(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	far := nowMS + 3_600_000
	r := e.syncOK(tok, req(nil, map[string]any{
		"folder":         []syncItem{folder(foID, "n", "sky", "news", 0, false, far, "d")},
		"podcast_folder": []syncItem{podcastFolder(feed, nil, nowMS+120_000, "d")},
	}))
	if r.Changes.Folder[0]["updated_at"] != float64(nowMS) || r.Changes.PodcastFolder[0]["updated_at"] != float64(nowMS+120_000) {
		t.Fatalf("clamp: %+v", r.Changes)
	}
}

func TestFolderDoesNotChangeOtherKinds(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("subscriptions", sub(feed, "t", nowMS, "d"))))
	r := e.syncOK(tok, req("1", map[string]any{"folder": []syncItem{foBase()}, "podcast_folder": []syncItem{podcastFolder(feed, foID, nowMS+10, "d")}}))
	if r.Cursor != "3" || len(r.Changes.Subscriptions) != 0 {
		t.Fatalf("%+v", r)
	}
	if all := e.syncOK(tok, req(nil, nil)); len(all.Changes.Subscriptions) != 1 || all.Changes.Subscriptions[0]["updated_at"] != float64(nowMS) {
		t.Errorf("subscription changed: %+v", all.Changes.Subscriptions)
	}
}

func TestFolderOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, map[string]any{
		"folder":         []syncItem{folder(foID, "Noticias 🎧", "violet", "comedy", int64(1)<<53-1, false, nowMS, "phone")},
		"podcast_folder": []syncItem{podcastFolder(feed, foID2, nowMS, "phone"), podcastFolder("https://b.example/rss", nil, nowMS, "phone")},
	}))
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"folder":[{"id":%q,"name":"Noticias 🎧","colour":"violet","icon":"comedy","position":9007199254740991,"removed":false,"updated_at":%d,"device_id":"phone"}],`+
		`"podcast_folder":[{"feed_url":%q,"folder_id":%q,"updated_at":%d,"device_id":"phone"},{"feed_url":"https://b.example/rss","folder_id":null,"updated_at":%d,"device_id":"phone"}],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`,
		foID, nowMS, feed, foID2, nowMS, nowMS)
	if !strings.Contains(rec.Body.String(), want) {
		t.Fatalf("pull = %s\nwant it to contain %s", rec.Body, want)
	}
	r := e.syncOK(tablet, req("3", map[string]any{
		"folder":         []syncItem{folder(foID, "Noticias", "sky", "news", 1, true, nowMS+1, "tablet")},
		"podcast_folder": []syncItem{podcastFolder(feed, nil, nowMS+1, "tablet")},
	}))
	if r.Cursor != "5" || r.Changes.Folder[0]["removed"] != true || r.Changes.PodcastFolder[0]["folder_id"] != nil {
		t.Fatalf("update: %+v", r)
	}
	r = e.syncOK(phone, req("5", map[string]any{
		"folder":         []syncItem{folder(foID, "old", "sky", "news", 1, false, nowMS, "phone")},
		"podcast_folder": []syncItem{podcastFolder(feed, foID, nowMS, "phone")},
	}))
	if r.Cursor != "5" || len(r.Changes.Folder) != 0 || len(r.Changes.PodcastFolder) != 0 {
		t.Fatalf("older write applied: %+v", r)
	}
}

// ---- the folders filter of a smart list definition ----

func TestSmartListDefinitionFoldersFilter(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	// Existing definitions (no folders key) stay valid and come back without it.
	e.syncOK(tok, req(nil, changes("smart_list", slBase())))
	rec := e.syncCall(tok, req(nil, nil))
	if strings.Contains(rec.Body.String(), `"folders"`) || !strings.Contains(rec.Body.String(), `"notify_new":false}`) {
		t.Fatalf("definition without folders = %s", rec.Body)
	}
	// With folders the key comes last, in the order sent, after the 14 others.
	ids := []string{foID, foID2}
	e.syncOK(tok, req("1", changes("smart_list", smartList(slID, "Commute", slDef("folders", ids), false, nowMS+1, "d"))))
	rec = e.syncCall(tok, req(nil, nil))
	want := fmt.Sprintf(`"notify_new":false,"folders":[%q,%q]},"removed":false`, foID, foID2)
	if !strings.Contains(rec.Body.String(), want) {
		t.Fatalf("pull = %s\nwant it to contain %s", rec.Body, want)
	}
	// A newer definition without the key drops the filter (whole item replaced).
	e.syncOK(tok, req("2", changes("smart_list", smartList(slID, "Commute", slDef(), false, nowMS+2, "d"))))
	if rec = e.syncCall(tok, req(nil, nil)); strings.Contains(rec.Body.String(), `"folders"`) {
		t.Errorf("filter kept: %s", rec.Body)
	}
	// A tombstone carries the definition too.
	if r := e.syncCall(tok, req("3", changes("smart_list", smartList(slID, "Commute", slDef("folders", ids), true, nowMS+3, "d")))); r.Code != 200 {
		t.Errorf("tombstone with folders = %d %s", r.Code, r.Body)
	}
}

func TestSmartListDefinitionFoldersValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	many := func(n int) []string {
		out := make([]string, n)
		for i := range out {
			out[i] = fmt.Sprintf("00000000-0000-4000-8000-%012d", i)
		}
		return out
	}
	bad := map[string]any{
		"null":              nil,
		"empty":             []string{},
		"51 ids":            many(51),
		"duplicate":         []string{foID, foID2, foID},
		"upper case":        []string{strings.ToUpper(foID)},
		"not a uuid":        []string{"nope"},
		"empty id":          []string{""},
		"without hyphens":   []string{strings.ReplaceAll(foID, "-", "")},
		"number item":       []any{5},
		"null item":         []any{nil},
		"object":            map[string]any{"a": 1},
		"string":            foID,
		"trailing space id": []string{foID + " "},
	}
	for name, v := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, changes("smart_list", smartList(slID, "n", slDef("folders", v), false, nowMS, "d"))))
			e.wantError(rec, 400, "invalid_request")
		})
	}
	// A case-variant key is an unknown key (the item is refused, not matched onto folders).
	e.wantError(e.syncCall(tok, req(nil, changes("smart_list", smartList(slID, "n", slDef("FOLDERS", []string{foID}), false, nowMS, "d")))), 400, "invalid_request")
	// Still exactly the known keys: another extra key is refused with or without folders.
	e.wantError(e.syncCall(tok, req(nil, changes("smart_list", smartList(slID, "n", slDef("folders", []string{foID}, "future", 1), false, nowMS, "d")))), 400, "invalid_request")
	e.wantError(e.syncCall(tok, req(nil, changes("smart_list", smartList(slID, "n", slDef("future", 1), false, nowMS, "d")))), 400, "invalid_request")
	// A definition that lacks another required key is still refused when folders is present.
	d := slDef("folders", []string{foID})
	delete(d, "sort")
	e.wantError(e.syncCall(tok, req(nil, changes("smart_list", smartList(slID, "n", d, false, nowMS, "d")))), 400, "invalid_request")
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	for name, v := range map[string][]string{"one id": {foID}, "50 ids": many(50)} {
		t.Run("accepted: "+name, func(t *testing.T) {
			if rec := e.syncCall(tok, req(nil, changes("smart_list", smartList(slID, "n", slDef("folders", v), false, nowMS, "d")))); rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
	// A duplicate member name is refused like any other duplicate key.
	raw := fmt.Sprintf(`{"changes":{"smart_list":[{"id":%q,"name":"n","colour":"sky","definition":%s,"removed":false,"updated_at":1,"device_id":"d"}]}}`, slID,
		strings.Replace(mustJSON(t, slDef()), `"sort"`, `"folders":["`+foID+`"],"folders":["`+foID2+`"],"sort"`, 1))
	e.wantError(e.syncCall(tok, raw), 400, "invalid_request")
}

func mustJSON(t *testing.T, v any) string {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestSmartListDefinitionFoldersOnPostgres(t *testing.T) {
	e := pgEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("smart_list", smartList(slID, "n", slDef("folders", []string{foID2, foID}), false, nowMS, "d"))))
	rec := e.syncCall(tok, req(nil, nil))
	if want := fmt.Sprintf(`"notify_new":false,"folders":[%q,%q]}`, foID2, foID); !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %s\nwant it to contain %s", rec.Body, want)
	}
}
