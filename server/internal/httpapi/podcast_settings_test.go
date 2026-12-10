package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

func podcast(url string, speed any, intro, outro int, at int64, dev string) syncItem {
	return syncItem{"feed_url": url, "speed": speed, "skip_intro_seconds": intro, "skip_outro_seconds": outro, "updated_at": at, "device_id": dev}
}

func podcastBody(items ...string) string {
	return `{"changes":{"podcast_settings":[` + strings.Join(items, ",") + `]}}`
}

func podcastRaw(speed, intro, outro string) string {
	return `{"feed_url":"https://f.example/rss","speed":` + speed + `,"skip_intro_seconds":` + intro + `,"skip_outro_seconds":` + outro + `,"updated_at":1,"device_id":"d"}`
}

func TestPodcastSettingsRoundTrip(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	r := e.syncOK(phone, req(nil, map[string]any{"podcast_settings": []syncItem{
		podcast(feed, 1.2, 30, 15, nowMS, "phone"),
		podcast("https://other.example/rss", nil, 0, 180, nowMS, "phone"),
	}}))
	if r.Cursor != "2" || r.More || len(r.Changes.PodcastSettings) != 2 {
		t.Fatalf("cursor %q more %v, %v", r.Cursor, r.More, r.Changes.PodcastSettings)
	}
	rec := e.syncCall(tablet, req(nil, nil))
	body := rec.Body.String()
	for _, want := range []string{
		fmt.Sprintf(`"podcast_settings":[{"feed_url":%q,"speed":1.2,"skip_intro_seconds":30,"skip_outro_seconds":15,"trim_level":null,"voice_boost":null,"skip_sponsor_chapters":null,"auto_transcribe":null,"episode_sort":null,"updated_at":%d,"device_id":"phone"}`, feed, nowMS),
		fmt.Sprintf(`{"feed_url":"https://other.example/rss","speed":null,"skip_intro_seconds":0,"skip_outro_seconds":180,"trim_level":null,"voice_boost":null,"skip_sponsor_chapters":null,"auto_transcribe":null,"episode_sort":null,"updated_at":%d,"device_id":"phone"}]`, nowMS),
	} {
		if rec.Code != 200 || !strings.Contains(body, want) {
			t.Errorf("= %d, body lacks %s:\n%s", rec.Code, want, body)
		}
	}
	// Other kinds are still there, in their own lists.
	if strings.Contains(body, `"settings":[{`) || !strings.Contains(body, `"queue":null`) {
		t.Errorf("body = %s", body)
	}
}

func TestPodcastSettingsAcceptsEveryAllowedValueCanonically(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	var items []string
	for i := 5; i <= 30; i++ {
		items = append(items, fmt.Sprintf(`{"feed_url":"https://f%d.example/rss","speed":%d.%d,"skip_intro_seconds":%d,"skip_outro_seconds":%d,"updated_at":1,"device_id":"d"}`,
			i, i/10, i%10, (i%37)*5%181/5*5, 180-(i%37)*5%181/5*5))
	}
	rec := e.syncCall(tok, podcastBody(items...))
	if rec.Code != 200 {
		t.Fatalf("= %d %s", rec.Code, rec.Body)
	}
	r := decode[syncResp](t, rec)
	if len(r.Changes.PodcastSettings) != 26 {
		t.Fatalf("%d items", len(r.Changes.PodcastSettings))
	}
	for i, it := range r.Changes.PodcastSettings {
		want := float64(i+5) / 10
		if it["speed"] != want {
			t.Errorf("item %d speed = %v, want %v", i, it["speed"], want)
		}
	}
	// Skips: every multiple of 5 from 0 to 180, in both fields.
	e2 := newEnv(t)
	tok = e2.signIn("a@example.com", "d").AccessToken
	for v := 0; v <= 180; v += 5 {
		if rec := e2.syncCall(tok, podcastBody(podcastRaw("null", fmt.Sprint(v), fmt.Sprint(180-v)))); rec.Code != 200 {
			t.Fatalf("skip %d = %d %s", v, rec.Code, rec.Body)
		}
	}
	// Equivalent spellings are stored as the number they are.
	rec = e2.syncCall(tok, podcastBody(
		`{"feed_url":"https://c.example/rss","speed":1.50,"skip_intro_seconds":15.0,"skip_outro_seconds":1.5e1,"updated_at":1,"device_id":"d"}`,
		`{"feed_url":"https://d.example/rss","speed":3.0,"skip_intro_seconds":-0,"skip_outro_seconds":0.0,"updated_at":1,"device_id":"d"}`,
		`{"feed_url":"https://e.example/rss","speed":1e0,"skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`))
	body := rec.Body.String()
	for _, want := range []string{`"speed":1.5,"skip_intro_seconds":15,"skip_outro_seconds":15`, `"speed":3,"skip_intro_seconds":0,"skip_outro_seconds":0`, `"speed":1,"skip_intro_seconds":5`} {
		if rec.Code != 200 || !strings.Contains(body, want) {
			t.Errorf("= %d, body lacks %s", rec.Code, want)
		}
	}
}

func TestPodcastSettingsRefusesInvalidItemsAndAppliesNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	const good = `{"feed_url":"https://good.example/rss","speed":1.5,"skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`
	pc := func(mod func(string) string) string { return podcastBody(good, mod(podcastRaw("1.5", "5", "5"))) }
	sub := func(old, new string) func(string) string {
		return func(s string) string {
			if !strings.Contains(s, old) {
				t.Fatalf("fixture lacks %s", old)
			}
			return strings.Replace(s, old, new, 1)
		}
	}
	long := strings.Repeat("a", 65)
	cases := map[string]string{
		"speed 0.4":                         podcastBody(good, podcastRaw("0.4", "5", "5")),
		"speed 0.45":                        podcastBody(good, podcastRaw("0.45", "5", "5")),
		"speed 0.55 is not a step":          podcastBody(good, podcastRaw("0.55", "5", "5")),
		"speed 1.25 is not a step":          podcastBody(good, podcastRaw("1.25", "5", "5")),
		"speed 3.1":                         podcastBody(good, podcastRaw("3.1", "5", "5")),
		"speed 3.05":                        podcastBody(good, podcastRaw("3.05", "5", "5")),
		"speed 0":                           podcastBody(good, podcastRaw("0", "5", "5")),
		"speed negative":                    podcastBody(good, podcastRaw("-1", "5", "5")),
		"speed string":                      podcastBody(good, podcastRaw(`"1.5"`, "5", "5")),
		"speed bool":                        podcastBody(good, podcastRaw("true", "5", "5")),
		"speed object":                      podcastBody(good, podcastRaw("{}", "5", "5")),
		"speed array":                       podcastBody(good, podcastRaw("[1.5]", "5", "5")),
		"speed 1.2 plus a hair":             podcastBody(good, podcastRaw("1.2000000000000001", "5", "5")),
		"speed below 0.5 by a hair":         podcastBody(good, podcastRaw("0.49999999999999999", "5", "5")),
		"speed above 3 by a hair":           podcastBody(good, podcastRaw("3.0000000000000001", "5", "5")),
		"speed huge":                        podcastBody(good, podcastRaw("1e999", "5", "5")),
		"speed too long":                    podcastBody(good, podcastRaw("1.5"+strings.Repeat("0", 40), "5", "5")),
		"speed omitted":                     podcastBody(good, `{"feed_url":"https://f.example/rss","skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`),
		"speed key in upper case only":      podcastBody(good, `{"feed_url":"https://f.example/rss","SPEED":1.5,"skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`),
		"intro 3":                           podcastBody(good, podcastRaw("null", "3", "5")),
		"intro 185":                         podcastBody(good, podcastRaw("null", "185", "5")),
		"intro 181":                         podcastBody(good, podcastRaw("null", "181", "5")),
		"intro negative":                    podcastBody(good, podcastRaw("null", "-5", "5")),
		"intro fraction":                    podcastBody(good, podcastRaw("null", "5.5", "5")),
		"intro 5 plus a hair":               podcastBody(good, podcastRaw("null", "5.0000000000000001", "5")),
		"intro 180 plus a hair":             podcastBody(good, podcastRaw("null", "180.0000000000000001", "5")),
		"intro string":                      podcastBody(good, podcastRaw("null", `"5"`, "5")),
		"intro null":                        podcastBody(good, podcastRaw("null", "null", "5")),
		"intro bool":                        podcastBody(good, podcastRaw("null", "false", "5")),
		"intro omitted":                     podcastBody(good, `{"feed_url":"https://f.example/rss","speed":null,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`),
		"outro 7":                           podcastBody(good, podcastRaw("null", "5", "7")),
		"outro 185":                         podcastBody(good, podcastRaw("null", "5", "185")),
		"outro negative":                    podcastBody(good, podcastRaw("null", "5", "-5")),
		"outro fraction":                    podcastBody(good, podcastRaw("null", "5", "10.5")),
		"outro 15 minus a hair":             podcastBody(good, podcastRaw("null", "5", "14.9999999999999999")),
		"outro string":                      podcastBody(good, podcastRaw("null", "5", `"5"`)),
		"outro null":                        podcastBody(good, podcastRaw("null", "5", "null")),
		"outro omitted":                     podcastBody(good, `{"feed_url":"https://f.example/rss","speed":null,"skip_intro_seconds":5,"updated_at":1,"device_id":"d"}`),
		"feed_url ftp":                      pc(sub("https://f.example", "ftp://f.example")),
		"feed_url without host":             pc(sub("https://f.example/rss", "https:///rss")),
		"feed_url empty":                    pc(sub("https://f.example/rss", "")),
		"feed_url userinfo":                 pc(sub("https://f.example", "https://u:p@f.example")),
		"feed_url user only":                pc(sub("https://f.example", "https://u@f.example")),
		"feed_url with a space":             pc(sub("https://f.example/rss", "https://f.example/a b")),
		"feed_url NUL":                      pc(sub("https://f.example/rss", `https://f.example/a\u0000b`)),
		"feed_url too long":                 pc(sub("https://f.example/rss", "https://f.example/"+strings.Repeat("a", 2040))),
		"feed_url number":                   pc(sub(`"https://f.example/rss"`, "5")),
		"feed_url null":                     pc(sub(`"https://f.example/rss"`, "null")),
		"feed_url omitted":                  podcastBody(good, `{"speed":null,"skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`),
		"updated_at omitted":                podcastBody(good, `{"feed_url":"https://f.example/rss","speed":null,"skip_intro_seconds":5,"skip_outro_seconds":5,"device_id":"d"}`),
		"updated_at negative":               pc(sub(`"updated_at":1`, `"updated_at":-1`)),
		"updated_at string":                 pc(sub(`"updated_at":1`, `"updated_at":"1"`)),
		"device_id omitted":                 podcastBody(good, `{"feed_url":"https://f.example/rss","speed":null,"skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1}`),
		"device_id empty":                   pc(sub(`"device_id":"d"`, `"device_id":""`)),
		"device_id too long":                pc(sub(`"device_id":"d"`, `"device_id":"`+long+`"`)),
		"device_id control":                 pc(sub(`"device_id":"d"`, `"device_id":"a\nb"`)),
		"item null":                         podcastBody(good, "null"),
		"item is a number":                  podcastBody(good, "5"),
		"item is an array":                  podcastBody(good, "[]"),
		"list null":                         `{"changes":{"podcast_settings":null}}`,
		"list null after an item":           `{"changes":{"podcast_settings":[` + good + `],"podcast_settings":null}}`,
		"list is an object":                 `{"changes":{"podcast_settings":{}}}`,
		"valid then a refused subscription": `{"changes":{"podcast_settings":[` + good + `],"subscriptions":[{"feed_url":"ftp://x","title":"t","added_at":0,"removed":false,"updated_at":1,"device_id":"d"}]}}`,
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, body)
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); strings.Contains(b, "good.example") || strings.Contains(b, "f.example") {
				t.Errorf("the message repeats a request value: %s", b)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.PodcastSettings) != 0 {
		t.Errorf("a refused request changed the account: %+v", r)
	}
}

func TestPodcastSettingsKeysMatchExactly(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	// A case variant never overwrites the real field; unknown keys are ignored.
	body := podcastBody(`{"feed_url":"https://f.example/rss?token=abc","FEED_URL":"https://x.example/rss","speed":1.5,"Speed":2.0,"skip_intro_seconds":10,"Skip_Intro_Seconds":20,"skip_outro_seconds":15,"updated_at":1,"device_id":"d","new_field":true}`)
	r := e.syncOK(tok, body)
	if len(r.Changes.PodcastSettings) != 1 {
		t.Fatalf("%+v", r.Changes.PodcastSettings)
	}
	it := r.Changes.PodcastSettings[0]
	if it["feed_url"] != "https://f.example/rss?token=abc" || it["speed"] != 1.5 || it["skip_intro_seconds"] != float64(10) || it["skip_outro_seconds"] != float64(15) {
		t.Errorf("item = %v", it)
	}
	if _, has := it["new_field"]; has {
		t.Errorf("unknown key returned: %v", it)
	}
	// The request wrapper ignores a case variant of the list key.
	if rec := e.syncCall(tok, `{"changes":{"PODCAST_SETTINGS":null,"podcast_settings":[]}}`); rec.Code != 200 {
		t.Errorf("= %d %s", rec.Code, rec.Body)
	}
	// Omitted list means none.
	if rec := e.syncCall(tok, `{"changes":{"subscriptions":[]}}`); rec.Code != 200 {
		t.Errorf("= %d %s", rec.Code, rec.Body)
	}
}

func TestPodcastSettingsCountTowardTheItemLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	mk := func(n int) []syncItem {
		var items []syncItem
		for i := 0; i < n; i++ {
			items = append(items, podcast(fmt.Sprintf("https://f%d.example/rss", i), nil, 0, 0, nowMS, "d"))
		}
		return items
	}
	e.wantError(e.syncCall(tok, req(nil, map[string]any{"podcast_settings": mk(1001)})), 400, "invalid_request")
	// 999 podcast settings + 1 subscription = 1000: accepted.
	rec := e.syncCall(tok, req(nil, map[string]any{"podcast_settings": mk(999), "subscriptions": []syncItem{sub(feed, "t", nowMS, "d")}}))
	if rec.Code != 200 {
		t.Fatalf("1000 items = %d %s", rec.Code, rec.Body)
	}
	// One more of another kind makes 1001 and nothing is applied.
	e2 := newEnv(t)
	tok = e2.signIn("a@example.com", "d").AccessToken
	e2.wantError(e2.syncCall(tok, req(nil, map[string]any{
		"podcast_settings": mk(999), "subscriptions": []syncItem{sub(feed, "t", nowMS, "d")}, "settings": []syncItem{setting("autoplay_queue", true, nowMS, "d")},
	})), 400, "invalid_request")
	if r := e2.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Errorf("a refused request changed the account: %+v", r)
	}
}

func TestPodcastSettingsMergeClampAndSequence(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, changes("subscriptions", sub(feed, "t", nowMS, "phone"))))               // seq 1
	e.syncOK(phone, req("1", changes("podcast_settings", podcast(feed, 1.5, 10, 0, nowMS, "phone")))) // seq 2
	e.syncOK(phone, req("2", changes("episode_states", ep(feed, "g", 1, nowMS, "phone"))))            // seq 3
	// The tablet's older write loses and gets the phone's item back.
	r := e.syncOK(tablet, req("1", changes("podcast_settings", podcast(feed, 2.0, 20, 5, nowMS-1, "tablet"))))
	if r.Cursor != "3" || len(r.Changes.PodcastSettings) != 1 || r.Changes.PodcastSettings[0]["speed"] != 1.5 || r.Changes.PodcastSettings[0]["device_id"] != "phone" || len(r.Changes.EpisodeStates) != 1 {
		t.Fatalf("loser: %+v", r)
	}
	// Equal stamp changes nothing; same time and a greater device id wins as a whole item.
	if r := e.syncOK(phone, req("3", changes("podcast_settings", podcast(feed, 3.0, 30, 30, nowMS, "phone")))); r.Cursor != "3" || len(r.Changes.PodcastSettings) != 0 {
		t.Errorf("equal stamp: %+v", r)
	}
	r = e.syncOK(tablet, req("3", changes("podcast_settings", podcast(feed, nil, 0, 25, nowMS, "tablet"))))
	if r.Cursor != "4" || len(r.Changes.PodcastSettings) != 1 {
		t.Fatalf("winner: %+v", r)
	}
	if it := r.Changes.PodcastSettings[0]; it["speed"] != nil || it["skip_intro_seconds"] != float64(0) || it["skip_outro_seconds"] != float64(25) {
		t.Errorf("whole item replaced: %v", it)
	}
	// Clamp: more than two minutes ahead is stored as the server clock.
	limit := nowMS + 2*60*1000
	r = e.syncOK(phone, req("4", map[string]any{"podcast_settings": []syncItem{
		podcast("https://a.example/rss", nil, 0, 0, limit, "d"),
		podcast("https://b.example/rss", nil, 0, 0, limit+1, "d"),
	}}))
	got := map[string]float64{}
	for _, it := range r.Changes.PodcastSettings {
		got[it["feed_url"].(string)] = it["updated_at"].(float64)
	}
	if got["https://a.example/rss"] != float64(limit) || got["https://b.example/rss"] != float64(nowMS) {
		t.Errorf("updated_at = %v, limit %d, now %d", got, limit, nowMS)
	}
}

func TestPodcastSettingsPageAcrossKinds(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	var subs, pcs []syncItem
	for i := 0; i < 300; i++ {
		subs = append(subs, sub(fmt.Sprintf("https://f%d.example/rss", i), "t", nowMS, "d"))
		pcs = append(pcs, podcast(fmt.Sprintf("https://f%d.example/rss", i), nil, 5, 5, nowMS, "d"))
	}
	e.syncOK(tok, req(nil, map[string]any{"subscriptions": subs, "podcast_settings": pcs}))
	p1 := e.syncOK(tok, req(nil, nil))
	if !p1.More || p1.Cursor != "500" || len(p1.Changes.Subscriptions) != 300 || len(p1.Changes.PodcastSettings) != 200 {
		t.Fatalf("page 1: %d subs %d podcast, more %v cursor %s", len(p1.Changes.Subscriptions), len(p1.Changes.PodcastSettings), p1.More, p1.Cursor)
	}
	p2 := e.syncOK(tok, req(p1.Cursor, nil))
	if p2.More || p2.Cursor != "600" || len(p2.Changes.PodcastSettings) != 100 || len(p2.Changes.Subscriptions) != 0 {
		t.Fatalf("page 2: %d podcast, more %v cursor %s", len(p2.Changes.PodcastSettings), p2.More, p2.Cursor)
	}
}

func TestPodcastSettingsOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, map[string]any{
		"subscriptions":    []syncItem{sub(feed, "Show", nowMS, "phone")},
		"podcast_settings": []syncItem{podcast(feed, 1.1, 45, 20, nowMS, "phone"), podcast("https://b.example/rss", nil, 0, 0, nowMS, "phone")},
	}))
	rec := e.syncCall(tablet, req(nil, nil))
	body := rec.Body.String()
	for _, want := range []string{`"speed":1.1,"skip_intro_seconds":45,"skip_outro_seconds":20`, `"speed":null,"skip_intro_seconds":0,"skip_outro_seconds":0`} {
		if rec.Code != 200 || !strings.Contains(body, want) {
			t.Errorf("= %d, body lacks %s:\n%s", rec.Code, want, body)
		}
	}
	if r := decode[syncResp](t, rec); r.Cursor != "3" {
		t.Errorf("cursor %s", r.Cursor)
	}
	// Last writer wins by device id at the same time; speed goes back to null.
	e.syncOK(tablet, req("3", changes("podcast_settings", podcast(feed, nil, 5, 5, nowMS, "tablet"))))
	r := e.syncOK(phone, req("3", nil))
	if r.Cursor != "4" || len(r.Changes.PodcastSettings) != 1 || r.Changes.PodcastSettings[0]["speed"] != nil || r.Changes.PodcastSettings[0]["device_id"] != "tablet" {
		t.Errorf("after the tablet's win: %+v", r)
	}
}
