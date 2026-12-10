package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

// ---- podcast_settings.skip_sponsor_chapters ----

func TestPodcastSettingsSponsorRoundTripAndWireShape(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	a, b := podcast(feed, 1.2, 30, 15, nowMS, "phone"), podcast("https://other.example/rss", nil, 0, 0, nowMS, "phone")
	c := podcast("https://third.example/rss", nil, 0, 0, nowMS, "phone")
	a["skip_sponsor_chapters"], b["skip_sponsor_chapters"] = true, false
	a["trim_level"], a["voice_boost"] = "medium", true
	e.syncOK(phone, req(nil, map[string]any{"podcast_settings": []syncItem{a, b, c}}))
	rec := e.syncCall(tablet, req(nil, nil))
	body := rec.Body.String()
	for _, want := range []string{
		fmt.Sprintf(`{"feed_url":%q,"speed":1.2,"skip_intro_seconds":30,"skip_outro_seconds":15,"trim_level":"medium","voice_boost":true,"skip_sponsor_chapters":true,"auto_transcribe":null,"episode_sort":null,"updated_at":%d,"device_id":"phone"}`, feed, nowMS),
		fmt.Sprintf(`{"feed_url":"https://other.example/rss","speed":null,"skip_intro_seconds":0,"skip_outro_seconds":0,"trim_level":null,"voice_boost":null,"skip_sponsor_chapters":false,"auto_transcribe":null,"episode_sort":null,"updated_at":%d,"device_id":"phone"}`, nowMS),
		fmt.Sprintf(`{"feed_url":"https://third.example/rss","speed":null,"skip_intro_seconds":0,"skip_outro_seconds":0,"trim_level":null,"voice_boost":null,"skip_sponsor_chapters":null,"auto_transcribe":null,"episode_sort":null,"updated_at":%d,"device_id":"phone"}`, nowMS),
	} {
		if rec.Code != 200 || !strings.Contains(body, want) {
			t.Errorf("= %d, body lacks %s:\n%s", rec.Code, want, body)
		}
	}
}

// Old clients omit the key: null, always present in responses.
func TestPodcastSettingsWithoutSponsorKeyIsNull(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	explicit := podcast("https://n.example/rss", nil, 5, 5, nowMS, "d")
	explicit["skip_sponsor_chapters"] = nil
	r := e.syncOK(tok, req(nil, map[string]any{"podcast_settings": []syncItem{podcast(feed, 1.5, 10, 0, nowMS, "d"), explicit}}))
	if len(r.Changes.PodcastSettings) != 2 {
		t.Fatalf("%+v", r.Changes.PodcastSettings)
	}
	for _, it := range r.Changes.PodcastSettings {
		if v, has := it["skip_sponsor_chapters"]; !has || v != nil {
			t.Errorf("skip_sponsor_chapters = %v (present %v), want an explicit null", v, has)
		}
	}
}

func TestPodcastSettingsSponsorValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	const good = `{"feed_url":"https://good.example/rss","speed":1.5,"skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`
	bad := map[string]string{
		"string":               `,"skip_sponsor_chapters":"true"`,
		"number":               `,"skip_sponsor_chapters":1`,
		"zero":                 `,"skip_sponsor_chapters":0`,
		"array":                `,"skip_sponsor_chapters":[true]`,
		"object":               `,"skip_sponsor_chapters":{}`,
		"valid effects, bad":   `,"trim_level":"light","voice_boost":true,"skip_sponsor_chapters":"yes"`,
		"bad effects, valid":   `,"trim_level":"max","skip_sponsor_chapters":true`,
		"bad boost, valid one": `,"voice_boost":"x","skip_sponsor_chapters":false`,
	}
	for name, extra := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, podcastBody(good, podcastFx(extra)))
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); !strings.Contains(b, "podcast_settings[1]") && !strings.Contains(b, "body must be a JSON object") {
				t.Errorf("message does not name the item: %s", rec.Body)
			}
		})
	}
	// A wrong type is the same generic message as the other booleans.
	a := e.syncCall(tok, podcastBody(podcastFx(`,"voice_boost":"yes"`)))
	b := e.syncCall(tok, podcastBody(podcastFx(`,"skip_sponsor_chapters":"yes"`)))
	if a.Code != 400 || a.Body.String() != b.Body.String() {
		t.Errorf("messages differ: %s vs %s", a.Body, b.Body)
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.PodcastSettings) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	for _, v := range []string{"true", "false", "null"} {
		if rec := e.syncCall(tok, podcastBody(podcastFx(`,"skip_sponsor_chapters":`+v))); rec.Code != 200 {
			t.Errorf("%s = %d %s", v, rec.Code, rec.Body)
		}
	}
	// A case variant of the key is no key: the value stays null.
	r := e.syncOK(tok, podcastBody(`{"feed_url":"https://v.example/rss","speed":null,"skip_intro_seconds":0,"skip_outro_seconds":0,"Skip_Sponsor_Chapters":true,"updated_at":1,"device_id":"d"}`))
	for _, it := range r.Changes.PodcastSettings {
		if it["feed_url"] == "https://v.example/rss" && it["skip_sponsor_chapters"] != nil {
			t.Errorf("case variant mapped: %v", it)
		}
	}
}

// Whole item LWW: the flag travels with the item, an older item changes nothing, a newer one without it resets it to null.
func TestPodcastSettingsSponsorLastWriterWins(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	with := podcast(feed, 1.5, 10, 0, nowMS, "phone")
	with["skip_sponsor_chapters"] = true
	e.syncOK(phone, req(nil, changes("podcast_settings", with)))
	older := podcast(feed, 2.0, 0, 0, nowMS-1, "tablet")
	older["skip_sponsor_chapters"] = false
	r := e.syncOK(phone, req(nil, changes("podcast_settings", older)))
	if it := r.Changes.PodcastSettings[0]; r.Cursor != "1" || it["skip_sponsor_chapters"] != true {
		t.Fatalf("older applied: %+v", r)
	}
	newer := podcast(feed, 1.5, 10, 0, nowMS+1, "phone") // an old app: no key
	r = e.syncOK(phone, req("1", changes("podcast_settings", newer)))
	if it := r.Changes.PodcastSettings[0]; r.Cursor != "2" || it["skip_sponsor_chapters"] != nil {
		t.Fatalf("newer: %+v", r)
	}
}

// The same wire behaviour on the real database.
func TestSponsorSyncOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	on, off := podcast(feed, nil, 0, 0, nowMS, "phone"), podcast("https://off.example/rss", nil, 0, 0, nowMS, "phone")
	on["skip_sponsor_chapters"], off["skip_sponsor_chapters"] = true, false
	e.syncOK(phone, req(nil, map[string]any{"podcast_settings": []syncItem{on, off, podcast("https://old.example/rss", 1.5, 5, 5, nowMS, "phone")}}))
	r := e.syncOK(tablet, req(nil, nil))
	if len(r.Changes.PodcastSettings) != 3 {
		t.Fatalf("podcast settings: %+v", r.Changes.PodcastSettings)
	}
	p := r.Changes.PodcastSettings
	if p[0]["skip_sponsor_chapters"] != true || p[1]["skip_sponsor_chapters"] != false || p[2]["skip_sponsor_chapters"] != nil {
		t.Fatalf("flags: %v %v %v", p[0], p[1], p[2])
	}
}
