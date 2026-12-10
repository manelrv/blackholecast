package httpapi_test

import (
	"strings"
	"testing"
)

// ---- podcast_settings.episode_sort and the default_episode_sort setting ----

func TestPodcastSettingsEpisodeSortRoundTrip(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	var items []syncItem
	for i, v := range []any{"newest", "oldest", "longest", "shortest", nil} {
		it := podcast("https://f"+string(rune('a'+i))+".example/rss", nil, 0, 0, nowMS, "phone")
		it["episode_sort"] = v
		items = append(items, it)
	}
	e.syncOK(phone, req(nil, map[string]any{"podcast_settings": items}))
	body := e.syncCall(tablet, req(nil, nil)).Body.String()
	for _, want := range []string{`"episode_sort":"newest"`, `"episode_sort":"oldest"`, `"episode_sort":"longest"`, `"episode_sort":"shortest"`, `"episode_sort":null`} {
		if !strings.Contains(body, want) {
			t.Errorf("body lacks %s: %s", want, body)
		}
	}
	if n := strings.Count(body, `"episode_sort":`); n != 5 {
		t.Errorf("episode_sort present in %d of 5 items: %s", n, body)
	}
}

func TestPodcastSettingsEpisodeSortValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	bad := map[string]string{
		"unknown value": `,"episode_sort":"random"`,
		"upper case":    `,"episode_sort":"Newest"`,
		"empty":         `,"episode_sort":""`,
		"boolean":       `,"episode_sort":true`,
		"number":        `,"episode_sort":1`,
		"array":         `,"episode_sort":["newest"]`,
	}
	for name, extra := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, podcastBody(podcastFx(extra)))
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); !strings.Contains(b, "podcast_settings[0]") && !strings.Contains(b, "body must be a JSON object") {
				t.Errorf("message does not name the item: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.PodcastSettings) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	for _, v := range []string{`"newest"`, `"oldest"`, `"longest"`, `"shortest"`, `null`} {
		if rec := e.syncCall(tok, podcastBody(podcastFx(`,"episode_sort":`+v))); rec.Code != 200 {
			t.Errorf("%s = %d %s", v, rec.Code, rec.Body)
		}
	}
}

// S8(b): an app from before the field omits the key; that must keep the
// stored order, while an explicit null (a new app) clears it.
func TestPodcastSettingsOmittedEpisodeSortKeepsStoredOrder(t *testing.T) {
	e := newEnv(t)
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	old := e.signIn("a@example.com", "old").AccessToken
	with := podcast(feed, nil, 0, 0, nowMS, "tablet")
	with["episode_sort"] = "longest"
	e.syncOK(tablet, req(nil, changes("podcast_settings", with)))

	oldItem := podcast(feed, 1.5, 10, 5, nowMS+1, "old") // no episode_sort key
	r := e.syncOK(old, req("1", changes("podcast_settings", oldItem)))
	it := r.Changes.PodcastSettings[0]
	if r.Cursor != "2" || it["episode_sort"] != "longest" || it["speed"] != 1.5 || it["skip_intro_seconds"] != float64(10) {
		t.Fatalf("omitted field: other fields must apply, order kept: %+v", r)
	}

	cleared := podcast(feed, 1.5, 10, 5, nowMS+2, "tablet")
	cleared["episode_sort"] = nil
	r = e.syncOK(tablet, req("2", changes("podcast_settings", cleared)))
	if it := r.Changes.PodcastSettings[0]; r.Cursor != "3" || it["episode_sort"] != nil {
		t.Fatalf("explicit null must clear: %+v", r)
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

// The response says the server stores episode_sort, so a client can tell it
// from an older server (which omits the list) before it relies on it.
func TestSyncResponseAdvertisesEpisodeSort(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	if body := e.syncCall(tok, req(nil, nil)).Body.String(); !strings.Contains(body, `"capabilities":["episode_sort"]`) {
		t.Errorf("no capability in %s", body)
	}
}
