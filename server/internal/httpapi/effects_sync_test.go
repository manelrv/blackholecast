package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

// ---- listening_stats.trim_saved_ms ----

func TestListeningStatsTrimSavedRoundTripAndWireShape(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, changes("listening_stats", statWith(stat(feed, "2026-11-24", "phone", 1000, nowMS), "trim_saved_ms", 777))))
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"listening_stats":[{"day":"2026-11-24","feed_url":%q,"device_id":"phone","listened_ms":1000,"speed_saved_ms":10,"skip_saved_ms":20,"trim_saved_ms":777,"updated_at":%d}]`, feed, nowMS)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), want) {
		t.Errorf("= %d, body lacks %s:\n%s", rec.Code, want, rec.Body)
	}
}

// An app from before the field omits it: the item is accepted and the
// response carries 0, so old clients keep syncing.
func TestListeningStatsWithoutTrimSavedDefaultsToZero(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, changes("listening_stats", stat(feed, "2026-11-24", "d", 5, nowMS))))
	if len(r.Changes.ListeningStats) != 1 || r.Changes.ListeningStats[0]["trim_saved_ms"] != float64(0) {
		t.Fatalf("%+v", r.Changes.ListeningStats)
	}
	// An explicit null reads like an omitted key (the other nullable-less fields refuse it, this optional one does not).
	r = e.syncOK(tok, req("1", changes("listening_stats", statWith(stat(feed, "2026-11-24", "d", 6, nowMS+1), "trim_saved_ms", nil))))
	if len(r.Changes.ListeningStats) != 1 || r.Changes.ListeningStats[0]["trim_saved_ms"] != float64(0) || r.Changes.ListeningStats[0]["listened_ms"] != float64(6) {
		t.Fatalf("%+v", r.Changes.ListeningStats)
	}
}

func TestListeningStatsTrimSavedValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	base := stat(feed, "2026-11-24", "d", 1, 1)
	const max = 9007199254740991
	bad := map[string]syncItem{
		"negative":       statWith(base, "trim_saved_ms", -1),
		"over 2^53-1":    statWith(base, "trim_saved_ms", max+1),
		"fraction":       statWith(base, "trim_saved_ms", 1.5),
		"string":         statWith(base, "trim_saved_ms", "1"),
		"boolean":        statWith(base, "trim_saved_ms", true),
		"array":          statWith(base, "trim_saved_ms", []int{1}),
		"object":         statWith(base, "trim_saved_ms", map[string]int{}),
		"huge exponent":  statWith(base, "trim_saved_ms", 1e300),
		"negative large": statWith(base, "trim_saved_ms", -max),
	}
	for name, it := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"subscriptions": []syncItem{sub(feed, "t", nowMS, "d")}, "listening_stats": []syncItem{it}}))
			e.wantError(rec, 400, "invalid_request")
			// A wrong JSON type is refused while decoding, with the generic body message, like every other field.
			if b := rec.Body.String(); !strings.Contains(b, "listening_stats[0]") && !strings.Contains(b, "body must be a JSON object") {
				t.Errorf("message does not name the item: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	for day, v := range map[string]int64{"2026-11-20": 0, "2026-11-21": 1, "2026-11-22": max} {
		it := statWith(stat(feed, day, "d", 1, 1), "trim_saved_ms", v)
		if rec := e.syncCall(tok, req(nil, changes("listening_stats", it))); rec.Code != 200 {
			t.Errorf("%d = %d %s", v, rec.Code, rec.Body)
		}
	}
	// A case variant of the key is no key: the field stays 0.
	r := e.syncOK(tok, req(nil, changes("listening_stats", statWith(stat(feed, "2026-10-01", "d", 1, 1), "TRIM_SAVED_MS", 9))))
	for _, it := range r.Changes.ListeningStats {
		if it["day"] == "2026-10-01" && it["trim_saved_ms"] != float64(0) {
			t.Errorf("case variant mapped: %v", it)
		}
	}
}

// Same row, whole-item last-write-wins, exactly like skip_saved_ms.
func TestListeningStatsTrimSavedLastWriterWins(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	put := func(cursor any, trim int, at int64) syncResp {
		return e.syncOK(tok, req(cursor, changes("listening_stats", statWith(stat(feed, "2026-11-24", "b", 100, at), "trim_saved_ms", trim))))
	}
	put(nil, 10, nowMS)
	if r := put(nil, 999, nowMS-1); r.Cursor != "1" || r.Changes.ListeningStats[0]["trim_saved_ms"] != float64(10) {
		t.Fatalf("older applied: %+v", r)
	}
	if r := put(nil, 999, nowMS); r.Cursor != "1" || r.Changes.ListeningStats[0]["trim_saved_ms"] != float64(10) {
		t.Fatalf("equal stamp applied: %+v", r)
	}
	r := put("1", 20, nowMS+1)
	if r.Cursor != "2" || len(r.Changes.ListeningStats) != 1 || r.Changes.ListeningStats[0]["trim_saved_ms"] != float64(20) {
		t.Fatalf("newer: %+v", r)
	}
	// A newer item from an old client (no key) replaces the whole row: trim goes back to 0, like every counter.
	r = e.syncOK(tok, req("2", changes("listening_stats", stat(feed, "2026-11-24", "b", 100, nowMS+2))))
	if r.Cursor != "3" || r.Changes.ListeningStats[0]["trim_saved_ms"] != float64(0) {
		t.Fatalf("old client item: %+v", r)
	}
}

// ---- podcast_settings.trim_level / voice_boost ----

func podcastFx(extra string) string {
	return `{"feed_url":"https://f.example/rss","speed":null,"skip_intro_seconds":0,"skip_outro_seconds":0` + extra + `,"updated_at":1,"device_id":"d"}`
}

func TestPodcastSettingsEffectsRoundTripAndWireShape(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	a, b := podcast(feed, 1.2, 30, 15, nowMS, "phone"), podcast("https://other.example/rss", nil, 0, 0, nowMS, "phone")
	a["trim_level"], a["voice_boost"] = "medium", true
	b["trim_level"], b["voice_boost"] = "off", false
	e.syncOK(phone, req(nil, map[string]any{"podcast_settings": []syncItem{a, b}}))
	rec := e.syncCall(tablet, req(nil, nil))
	body := rec.Body.String()
	for _, want := range []string{
		fmt.Sprintf(`{"feed_url":%q,"speed":1.2,"skip_intro_seconds":30,"skip_outro_seconds":15,"trim_level":"medium","voice_boost":true,"skip_sponsor_chapters":null,"auto_transcribe":null,"episode_sort":null,"updated_at":%d,"device_id":"phone"}`, feed, nowMS),
		fmt.Sprintf(`{"feed_url":"https://other.example/rss","speed":null,"skip_intro_seconds":0,"skip_outro_seconds":0,"trim_level":"off","voice_boost":false,"skip_sponsor_chapters":null,"auto_transcribe":null,"episode_sort":null,"updated_at":%d,"device_id":"phone"}`, nowMS),
	} {
		if rec.Code != 200 || !strings.Contains(body, want) {
			t.Errorf("= %d, body lacks %s:\n%s", rec.Code, want, body)
		}
	}
}

// Old clients omit both keys: null (follow the global setting), always present.
func TestPodcastSettingsWithoutEffectsAreNull(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	explicit := podcast("https://n.example/rss", nil, 5, 5, nowMS, "d")
	explicit["trim_level"], explicit["voice_boost"] = nil, nil
	r := e.syncOK(tok, req(nil, map[string]any{"podcast_settings": []syncItem{podcast(feed, 1.5, 10, 0, nowMS, "d"), explicit}}))
	if len(r.Changes.PodcastSettings) != 2 {
		t.Fatalf("%+v", r.Changes.PodcastSettings)
	}
	for _, it := range r.Changes.PodcastSettings {
		for _, k := range []string{"trim_level", "voice_boost"} {
			if v, has := it[k]; !has || v != nil {
				t.Errorf("%s = %v (present %v), want an explicit null", k, v, has)
			}
		}
	}
}

func TestPodcastSettingsEffectsValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	const good = `{"feed_url":"https://good.example/rss","speed":1.5,"skip_intro_seconds":5,"skip_outro_seconds":5,"updated_at":1,"device_id":"d"}`
	bad := map[string]string{
		"trim_level unknown":    `,"trim_level":"heavy"`,
		"trim_level upper case": `,"trim_level":"Light"`,
		"trim_level all caps":   `,"trim_level":"OFF"`,
		"trim_level empty":      `,"trim_level":""`,
		"trim_level padded":     `,"trim_level":"light "`,
		"trim_level number":     `,"trim_level":1`,
		"trim_level bool":       `,"trim_level":true`,
		"trim_level array":      `,"trim_level":["off"]`,
		"trim_level object":     `,"trim_level":{}`,
		"voice_boost string":    `,"voice_boost":"true"`,
		"voice_boost number":    `,"voice_boost":1`,
		"voice_boost zero":      `,"voice_boost":0`,
		"voice_boost array":     `,"voice_boost":[true]`,
		"voice_boost object":    `,"voice_boost":{}`,
		"valid trim, bad boost": `,"trim_level":"light","voice_boost":"yes"`,
		"bad trim, valid boost": `,"trim_level":"max","voice_boost":true`,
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
	for _, lvl := range []string{"off", "light", "medium", "strong"} {
		for _, boost := range []string{"true", "false", "null"} {
			body := podcastBody(podcastFx(`,"trim_level":"` + lvl + `","voice_boost":` + boost))
			if rec := e.syncCall(tok, body); rec.Code != 200 {
				t.Errorf("%s/%s = %d %s", lvl, boost, rec.Code, rec.Body)
			}
		}
	}
	// A case variant of a key is no key: the value stays null.
	r := e.syncOK(tok, podcastBody(`{"feed_url":"https://v.example/rss","speed":null,"skip_intro_seconds":0,"skip_outro_seconds":0,"TRIM_LEVEL":"strong","Voice_Boost":true,"updated_at":1,"device_id":"d"}`))
	for _, it := range r.Changes.PodcastSettings {
		if it["feed_url"] == "https://v.example/rss" && (it["trim_level"] != nil || it["voice_boost"] != nil) {
			t.Errorf("case variant mapped: %v", it)
		}
	}
}

// Whole item LWW: the effects travel with the item, an older item changes nothing, a newer one without them resets both to null.
func TestPodcastSettingsEffectsLastWriterWins(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	with := podcast(feed, 1.5, 10, 0, nowMS, "phone")
	with["trim_level"], with["voice_boost"] = "strong", true
	e.syncOK(phone, req(nil, changes("podcast_settings", with)))
	older := podcast(feed, 2.0, 0, 0, nowMS-1, "tablet")
	older["trim_level"], older["voice_boost"] = "off", false
	r := e.syncOK(phone, req(nil, changes("podcast_settings", older)))
	if it := r.Changes.PodcastSettings[0]; r.Cursor != "1" || it["trim_level"] != "strong" || it["voice_boost"] != true {
		t.Fatalf("older applied: %+v", r)
	}
	newer := podcast(feed, 1.5, 10, 0, nowMS+1, "phone") // an old app: no effect keys
	r = e.syncOK(phone, req("1", changes("podcast_settings", newer)))
	if it := r.Changes.PodcastSettings[0]; r.Cursor != "2" || it["trim_level"] != nil || it["voice_boost"] != nil {
		t.Fatalf("newer: %+v", r)
	}
}

// The same wire behaviour on the real database (columns, defaults, checks).
func TestEffectsSyncOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	const max = 9007199254740991
	pod := podcast(feed, nil, 0, 0, nowMS, "phone")
	pod["trim_level"], pod["voice_boost"] = "light", false
	e.syncOK(phone, req(nil, map[string]any{
		"listening_stats": []syncItem{
			statWith(stat(feed, "2026-11-24", "phone", 1, nowMS), "trim_saved_ms", max),
			stat(feed, "2026-11-23", "phone", 2, nowMS), // an old app: no trim_saved_ms
		},
		"podcast_settings": []syncItem{pod, podcast("https://old.example/rss", 1.5, 5, 5, nowMS, "phone")},
	}))
	r := e.syncOK(tablet, req(nil, nil))
	if len(r.Changes.ListeningStats) != 2 || r.Changes.ListeningStats[0]["trim_saved_ms"] != float64(max) || r.Changes.ListeningStats[1]["trim_saved_ms"] != float64(0) {
		t.Fatalf("stats: %+v", r.Changes.ListeningStats)
	}
	if len(r.Changes.PodcastSettings) != 2 {
		t.Fatalf("podcast settings: %+v", r.Changes.PodcastSettings)
	}
	if a, b := r.Changes.PodcastSettings[0], r.Changes.PodcastSettings[1]; a["trim_level"] != "light" || a["voice_boost"] != false || b["trim_level"] != nil || b["voice_boost"] != nil {
		t.Fatalf("effects: %v %v", a, b)
	}
	// Older stamp loses on the database too.
	older := statWith(stat(feed, "2026-11-24", "phone", 1, nowMS-1), "trim_saved_ms", 5)
	if r := e.syncOK(phone, req(nil, changes("listening_stats", older))); r.Changes.ListeningStats[0]["trim_saved_ms"] != float64(max) {
		t.Fatalf("older applied: %+v", r.Changes.ListeningStats)
	}
}

// A bad existing counter keeps its exact previous message (trim_saved_ms or
// not in the request); a bad trim_saved_ms has its own.
func TestListeningStatsCounterMessages(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	base := stat(feed, "2026-11-24", "d", 1, 1)
	for name, c := range map[string]struct {
		it   syncItem
		want string
	}{
		"listened_ms":   {statWith(base, "listened_ms", -1), "changes.listening_stats[0]: listened_ms, speed_saved_ms and skip_saved_ms must be integers from 0 to 9007199254740991"},
		"speed_saved":   {statWith(base, "speed_saved_ms", -1), "changes.listening_stats[0]: listened_ms, speed_saved_ms and skip_saved_ms must be integers from 0 to 9007199254740991"},
		"skip_saved":    {statWith(base, "skip_saved_ms", -1), "changes.listening_stats[0]: listened_ms, speed_saved_ms and skip_saved_ms must be integers from 0 to 9007199254740991"},
		"trim_saved_ms": {statWith(base, "trim_saved_ms", -1), "changes.listening_stats[0].trim_saved_ms must be an integer from 0 to 9007199254740991"},
	} {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"listening_stats": []syncItem{c.it}}))
			e.wantError(rec, 400, "invalid_request")
			if !strings.Contains(rec.Body.String(), c.want) {
				t.Errorf("message = %s, want %q", rec.Body, c.want)
			}
		})
	}
}
