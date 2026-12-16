package httpapi_test

import (
	"strings"
	"testing"
)

// ---- the episode_sort kind (its own item and stamp) and the default_episode_sort setting ----

func sortItem(feedURL string, sort any, at int64, dev string) syncItem {
	return syncItem{"feed_url": feedURL, "sort": sort, "updated_at": at, "device_id": dev}
}

func TestEpisodeSortRoundTrip(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	var items []syncItem
	for i, v := range []any{"newest", "oldest", "longest", "shortest", nil} {
		items = append(items, sortItem("https://f"+string(rune('a'+i))+".example/rss", v, nowMS, "phone"))
	}
	e.syncOK(phone, req(nil, map[string]any{"episode_sort": items}))
	body := e.syncCall(tablet, req(nil, nil)).Body.String()
	for _, want := range []string{`"sort":"newest"`, `"sort":"oldest"`, `"sort":"longest"`, `"sort":"shortest"`, `"sort":null`} {
		if !strings.Contains(body, want) {
			t.Errorf("body lacks %s: %s", want, body)
		}
	}
	if !strings.Contains(body, `"episode_sort":[{"feed_url":"https://fa.example/rss","sort":"newest","updated_at":`) {
		t.Errorf("wire shape: %s", body)
	}
}

func TestEpisodeSortValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	const pre = `{"changes":{"episode_sort":[`
	const post = `]}}`
	bad := map[string]string{
		"unknown value": `{"feed_url":"https://f.example/rss","sort":"random","updated_at":1,"device_id":"d"}`,
		"upper case":    `{"feed_url":"https://f.example/rss","sort":"Newest","updated_at":1,"device_id":"d"}`,
		"empty":         `{"feed_url":"https://f.example/rss","sort":"","updated_at":1,"device_id":"d"}`,
		"number":        `{"feed_url":"https://f.example/rss","sort":1,"updated_at":1,"device_id":"d"}`,
		"no feed":       `{"sort":"newest","updated_at":1,"device_id":"d"}`,
		"bad feed":      `{"feed_url":"ftp://f.example/rss","sort":"newest","updated_at":1,"device_id":"d"}`,
		"no stamp":      `{"feed_url":"https://f.example/rss","sort":"newest","device_id":"d"}`,
		"negative":      `{"feed_url":"https://f.example/rss","sort":"newest","updated_at":-1,"device_id":"d"}`,
		"no device":     `{"feed_url":"https://f.example/rss","sort":"newest","updated_at":1}`,
	}
	for name, item := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, pre+item+post)
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); !strings.Contains(b, "episode_sort[0]") && !strings.Contains(b, "body must be a JSON object") {
				t.Errorf("message does not name the item: %s", b)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	// An omitted sort is the default order, like null.
	if rec := e.syncCall(tok, pre+`{"feed_url":"https://f.example/rss","updated_at":1,"device_id":"d"}`+post); rec.Code != 200 {
		t.Errorf("omitted sort = %d %s", rec.Code, rec.Body)
	}
}

// The order has its own stamp: a legacy podcast_settings item, which knows
// nothing of it, can neither erase it nor be refused for it, and a clear is an
// explicit null of the sort's own item.
func TestEpisodeSortIsIndependentOfPodcastSettings(t *testing.T) {
	e := newEnv(t)
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	old := e.signIn("a@example.com", "old").AccessToken
	e.syncOK(tablet, req(nil, changes("episode_sort", sortItem(feed, "longest", nowMS, "tablet"))))
	r := e.syncOK(old, req("1", changes("podcast_settings", podcast(feed, 1.5, 10, 5, nowMS+1, "old"))))
	if len(r.Changes.PodcastSettings) != 1 || len(r.Changes.EpisodeSort) != 0 || r.Cursor != "2" {
		t.Fatalf("legacy item: %+v", r)
	}
	r = e.syncOK(old, req(nil, nil))
	if len(r.Changes.EpisodeSort) != 1 || r.Changes.EpisodeSort[0]["sort"] != "longest" {
		t.Fatalf("sort lost: %+v", r.Changes.EpisodeSort)
	}
	older := e.syncOK(tablet, req("2", changes("episode_sort", sortItem(feed, "oldest", nowMS-1, "tablet"))))
	if older.Cursor != "2" {
		t.Fatalf("older stamp applied: %+v", older)
	}
	cleared := e.syncOK(tablet, req("2", changes("episode_sort", sortItem(feed, nil, nowMS+2, "tablet"))))
	if len(cleared.Changes.EpisodeSort) != 1 || cleared.Changes.EpisodeSort[0]["sort"] != nil {
		t.Fatalf("clear: %+v", cleared)
	}
}

func TestDefaultEpisodeSortSetting(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	for _, v := range []any{"newest", "oldest", "longest", "shortest"} {
		if rec := e.syncCall(tok, req(nil, changes("settings", setting("default_episode_sort", v, nowMS, "d")))); rec.Code != 200 {
			t.Errorf("%v = %d %s", v, rec.Code, rec.Body)
		}
	}
	for name, v := range map[string]any{"unknown": "random", "upper": "Newest", "empty": "", "number": 1, "null": nil, "bool": true} {
		t.Run(name, func(t *testing.T) {
			e.wantError(e.syncCall(tok, req(nil, changes("settings", setting("default_episode_sort", v, nowMS, "d")))), 400, "invalid_request")
		})
	}
}

// The response says the server stores the order, so a client can tell it from
// an older server (which omits the list) before it sends it anything.
func TestSyncResponseAdvertisesEpisodeSort(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	if body := e.syncCall(tok, req(nil, nil)).Body.String(); !strings.Contains(body, `"capabilities":["episode_sort","radio_favourite","last_station"]`) {
		t.Errorf("no capability in %s", body)
	}
}
