package httpapi_test

import (
	"strings"
	"testing"
)

// ---- podcast_settings.auto_transcribe and generated_transcript.platform (D35) ----

func TestPodcastSettingsAutoTranscribeRoundTrip(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	always, never := podcast(feed, nil, 0, 0, nowMS, "phone"), podcast("https://never.example/rss", nil, 0, 0, nowMS, "phone")
	always["auto_transcribe"], never["auto_transcribe"] = "always", "never"
	explicit := podcast("https://null.example/rss", nil, 0, 0, nowMS, "phone")
	explicit["auto_transcribe"] = nil
	// An app from before the field omits the key.
	e.syncOK(phone, req(nil, map[string]any{"podcast_settings": []syncItem{always, never, explicit, podcast("https://old.example/rss", 1.5, 5, 5, nowMS, "phone")}}))
	rec := e.syncCall(tablet, req(nil, nil))
	body := rec.Body.String()
	for _, want := range []string{
		`"skip_sponsor_chapters":null,"auto_transcribe":"always","episode_sort":null,"updated_at"`,
		`"skip_sponsor_chapters":null,"auto_transcribe":"never","episode_sort":null,"updated_at"`,
		`"skip_sponsor_chapters":null,"auto_transcribe":null,"episode_sort":null,"updated_at"`,
	} {
		if rec.Code != 200 || !strings.Contains(body, want) {
			t.Errorf("= %d, body lacks %s:\n%s", rec.Code, want, body)
		}
	}
	if n := strings.Count(body, `"auto_transcribe":`); n != 4 {
		t.Errorf("auto_transcribe present in %d of 4 items: %s", n, body)
	}
}

func TestPodcastSettingsAutoTranscribeValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	const good = `{"feed_url":"https://good.example/rss","speed":1.5,"skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`
	bad := map[string]string{
		"unknown value":  `,"auto_transcribe":"sometimes"`,
		"upper case":     `,"auto_transcribe":"Always"`,
		"empty":          `,"auto_transcribe":""`,
		"general word":   `,"auto_transcribe":"general"`,
		"boolean":        `,"auto_transcribe":true`,
		"number":         `,"auto_transcribe":1`,
		"array":          `,"auto_transcribe":["always"]`,
		"valid then bad": `,"trim_level":"light","auto_transcribe":"yes"`,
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
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.PodcastSettings) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	for _, v := range []string{`"always"`, `"never"`, `null`} {
		if rec := e.syncCall(tok, podcastBody(podcastFx(`,"auto_transcribe":`+v))); rec.Code != 200 {
			t.Errorf("%s = %d %s", v, rec.Code, rec.Body)
		}
	}
	// A case variant of the key is no key: the value stays null.
	r := e.syncOK(tok, podcastBody(`{"feed_url":"https://v.example/rss","speed":null,"skip_intro_seconds":0,"skip_outro_seconds":0,"Auto_Transcribe":"always","updated_at":1,"device_id":"d"}`))
	for _, it := range r.Changes.PodcastSettings {
		if it["feed_url"] == "https://v.example/rss" && it["auto_transcribe"] != nil {
			t.Errorf("case variant mapped: %v", it)
		}
	}
}

// Whole item LWW: the choice travels with the item; a newer item without it resets it to null.
func TestPodcastSettingsAutoTranscribeLastWriterWins(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	with := podcast(feed, nil, 0, 0, nowMS, "phone")
	with["auto_transcribe"] = "always"
	e.syncOK(phone, req(nil, changes("podcast_settings", with)))
	older := podcast(feed, nil, 0, 0, nowMS-1, "tablet")
	older["auto_transcribe"] = "never"
	r := e.syncOK(phone, req(nil, changes("podcast_settings", older)))
	if it := r.Changes.PodcastSettings[0]; r.Cursor != "1" || it["auto_transcribe"] != "always" {
		t.Fatalf("older applied: %+v", r)
	}
	newer := podcast(feed, nil, 0, 0, nowMS+1, "phone")
	newer["auto_transcribe"] = "never"
	r = e.syncOK(phone, req("1", changes("podcast_settings", newer)))
	if it := r.Changes.PodcastSettings[0]; r.Cursor != "2" || it["auto_transcribe"] != "never" {
		t.Fatalf("newer: %+v", r)
	}
	reset := podcast(feed, nil, 0, 0, nowMS+2, "phone")
	r = e.syncOK(phone, req("2", changes("podcast_settings", reset)))
	if it := r.Changes.PodcastSettings[0]; r.Cursor != "3" || it["auto_transcribe"] != nil {
		t.Fatalf("reset: %+v", r)
	}
}

func TestTranscriptPlatformRoundTrip(t *testing.T) {
	e := newEnv(t)
	mac := e.signIn("a@example.com", "mac").AccessToken
	phone := e.signIn("a@example.com", "phone").AccessToken
	var items []syncItem
	for i, p := range []any{"macos", "ios", "android", "windows", "linux", nil, "absent"} {
		it := transcriptMeta(transcriptID(feed, string(rune('a'+i))), feed, string(rune('a'+i)), 1, strings.Repeat("0", 64), false, nowMS, "mac")
		if p != "absent" {
			it["platform"] = p
		}
		items = append(items, it)
	}
	e.syncOK(mac, req(nil, map[string]any{"generated_transcript": items}))
	rec := e.syncCall(phone, req(nil, nil))
	body := rec.Body.String()
	for _, want := range []string{`"platform":"macos"`, `"platform":"ios"`, `"platform":"android"`, `"platform":"windows"`, `"platform":"linux"`} {
		if !strings.Contains(body, want) {
			t.Errorf("body lacks %s: %s", want, body)
		}
	}
	if n := strings.Count(body, `"platform":null`); n != 2 {
		t.Errorf("null platform in %d items, want 2 (explicit null and omitted): %s", n, body)
	}
	if n := strings.Count(body, `"platform":`); n != 7 {
		t.Errorf("platform present in %d of 7 items: %s", n, body)
	}
	if !strings.Contains(body, `"device_id":"mac","platform":"macos"}`) {
		t.Errorf("platform is not the last key of the item: %s", body)
	}
}

func TestTranscriptPlatformValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	for name, v := range map[string]any{"unknown": "beos", "upper case": "MacOS", "empty": "", "number": 1, "boolean": true, "array": []string{"macos"}, "web": "web"} {
		t.Run(name, func(t *testing.T) {
			it := transcriptMeta(tid, feed, "ep1", 1, strings.Repeat("0", 64), false, nowMS, "d")
			it["platform"] = v
			rec := e.syncCall(tok, req(nil, changes("generated_transcript", it)))
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); !strings.Contains(b, "generated_transcript[0]") && !strings.Contains(b, "body must be a JSON object") {
				t.Errorf("message does not name the item: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.GeneratedTranscript) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
}

// The merge takes the whole item: a newer item without platform resets it to null.
func TestTranscriptPlatformLastWriterWins(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	h := strings.Repeat("1", 64)
	a := transcriptMeta(tid, feed, "ep1", 1, h, false, nowMS, "d")
	a["platform"] = "macos"
	e.syncOK(tok, req(nil, changes("generated_transcript", a)))
	b := transcriptMeta(tid, feed, "ep1", 1, h, false, nowMS+1, "d")
	r := e.syncOK(tok, req("1", changes("generated_transcript", b)))
	if len(r.Changes.GeneratedTranscript) != 1 || r.Changes.GeneratedTranscript[0]["platform"] != nil {
		t.Fatalf("%+v", r.Changes.GeneratedTranscript)
	}
}
