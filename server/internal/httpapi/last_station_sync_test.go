package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

// ---- the last_station setting (live radio, D52, S4.8.1) ----

func lastStation() map[string]any {
	return map[string]any{"id": radioID, "name": "RAC1", "stream_url": "https://radio.example/live.mp3", "favicon": "https://radio.example/logo.png",
		"country_code": "ES", "languages": []string{"ca", "catalan"}, "hls": false, "played_at": nowMS}
}

func lastStationWith(k string, v any) map[string]any {
	s := lastStation()
	if v == nil {
		delete(s, k)
	} else {
		s[k] = v
	}
	return s
}

func TestSyncResponseAdvertisesLastStation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	if body := e.syncCall(tok, req(nil, nil)).Body.String(); !strings.Contains(body, `"capabilities":["episode_sort","radio_favourite","last_station"]`) {
		t.Errorf("no capability in %s", body)
	}
}

func TestLastStationRoundTripsWithItsExactWireShapeAndIsLastWriterWins(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, changes("settings", setting("last_station", lastStation(), nowMS, "phone"))))
	body := e.syncCall(tablet, req(nil, nil)).Body.String()
	want := fmt.Sprintf(`"settings":[{"key":"last_station","value":{"id":%q,"name":"RAC1","stream_url":"https://radio.example/live.mp3","favicon":"https://radio.example/logo.png","country_code":"ES","languages":["ca","catalan"],"hls":false,"played_at":%d},"updated_at":%d,"device_id":"phone"}]`, radioID, nowMS, nowMS)
	if !strings.Contains(body, want) {
		t.Errorf("wire shape:\n%s\nwant\n%s", body, want)
	}
	// An older stamp loses; a newer clear (null) wins and is returned as null.
	if r := e.syncOK(tablet, req("1", changes("settings", setting("last_station", lastStationWith("name", "Old"), nowMS-1, "tablet")))); len(r.Changes.Settings) != 0 {
		t.Fatalf("older stamp applied: %+v", r)
	}
	r := e.syncOK(tablet, req("1", changes("settings", setting("last_station", nil, nowMS+1, "tablet"))))
	if len(r.Changes.Settings) != 1 || r.Changes.Settings[0]["value"] != nil || r.Cursor != "2" {
		t.Fatalf("clear: %+v", r)
	}
	if body := e.syncCall(phone, req("1", nil)).Body.String(); !strings.Contains(body, `"settings":[{"key":"last_station","value":null,"updated_at":`) {
		t.Errorf("the clear is not returned as null: %s", body)
	}
	// A station written after the clear wins again.
	r = e.syncOK(phone, req("2", changes("settings", setting("last_station", lastStationWith("name", "Flaix FM"), nowMS+2, "phone"))))
	if len(r.Changes.Settings) != 1 || r.Changes.Settings[0]["value"].(map[string]any)["name"] != "Flaix FM" {
		t.Fatalf("station after clear: %+v", r)
	}
}

func TestLastStationValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	long := strings.Repeat("a", 2049)
	manyLangs := make([]string, 11)
	for i := range manyLangs {
		manyLangs[i] = "ca"
	}
	bad := map[string]any{
		"a string":             "RAC1",
		"a number":             1,
		"a boolean":            true,
		"an array":             []any{},
		"empty object":         map[string]any{},
		"no id":                lastStationWith("id", nil),
		"empty id":             lastStationWith("id", ""),
		"id over 128":          lastStationWith("id", strings.Repeat("a", 129)),
		"id control":           lastStationWith("id", "a\nb"),
		"id number":            lastStationWith("id", 1),
		"no name":              lastStationWith("name", nil),
		"empty name":           lastStationWith("name", ""),
		"name over 200":        lastStationWith("name", strings.Repeat("é", 201)),
		"name with NUL":        lastStationWith("name", "a\x00b"),
		"no stream url":        lastStationWith("stream_url", nil),
		"ftp stream":           lastStationWith("stream_url", "ftp://radio.example/live"),
		"javascript stream":    lastStationWith("stream_url", "javascript:alert(1)"),
		"stream no host":       lastStationWith("stream_url", "https:///live"),
		"stream credentials":   lastStationWith("stream_url", "https://user:pw@radio.example/live"),
		"stream with space":    lastStationWith("stream_url", "https://radio.example/a b"),
		"stream over 2048":     lastStationWith("stream_url", "https://radio.example/"+long),
		"favicon ftp":          lastStationWith("favicon", "ftp://radio.example/logo.png"),
		"favicon over 2048":    lastStationWith("favicon", "https://radio.example/"+long),
		"favicon number":       lastStationWith("favicon", 1),
		"country lower":        lastStationWith("country_code", "es"),
		"country three":        lastStationWith("country_code", "ESP"),
		"country number":       lastStationWith("country_code", 34),
		"no languages":         lastStationWith("languages", nil),
		"languages string":     lastStationWith("languages", "ca"),
		"language number":      lastStationWith("languages", []any{1}),
		"language empty":       lastStationWith("languages", []string{""}),
		"language over 32":     lastStationWith("languages", []string{strings.Repeat("a", 33)}),
		"too many languages":   lastStationWith("languages", manyLangs),
		"no hls":               lastStationWith("hls", nil),
		"hls string":           lastStationWith("hls", "false"),
		"no played_at":         lastStationWith("played_at", nil),
		"negative played_at":   lastStationWith("played_at", -1),
		"fractional played_at": lastStationWith("played_at", 1.5),
		"played_at over 2^53":  lastStationWith("played_at", int64(1)<<53),
		"camel case key": func() map[string]any {
			s := lastStation()
			s["streamUrl"] = s["stream_url"]
			delete(s, "stream_url")
			return s
		}(),
	}
	for name, value := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, changes("settings", setting("last_station", value, nowMS, "d"))))
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); !strings.Contains(b, "settings[0]") {
				t.Errorf("message does not name the item: %s", b)
			}
		})
	}
	// A request without the value at all is refused too (null is a value, omission is not).
	e.wantError(e.syncCall(tok, req(nil, changes("settings", syncItem{"key": "last_station", "updated_at": nowMS, "device_id": "d"}))), 400, "invalid_request")
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	// The limits themselves, an omitted favicon and country, keys the server
	// does not know and a lower-case URL scheme are valid; the stored value is
	// canonical (unknown keys dropped).
	edge := lastStation()
	edge["id"], edge["name"] = strings.Repeat("a", 128), strings.Repeat("é", 200)
	edge["stream_url"] = "HTTP://radio.example/" + long[:2048-len("HTTP://radio.example/")]
	edge["languages"] = []string{strings.Repeat("a", 32), "ca", "es", "en", "fr", "de", "it", "pt", "nl", "sv"}
	edge["played_at"] = int64(1)<<53 - 1
	edge["extra"] = "ignored"
	delete(edge, "favicon")
	delete(edge, "country_code")
	r := e.syncOK(tok, req(nil, changes("settings", setting("last_station", edge, nowMS, "d"))))
	if len(r.Changes.Settings) != 1 {
		t.Fatalf("valid edge value: %+v", r)
	}
	got := r.Changes.Settings[0]["value"].(map[string]any)
	if _, ok := got["extra"]; ok || got["favicon"] != nil || got["country_code"] != nil {
		t.Errorf("not canonical: %+v", got)
	}
}

// Only last_station among the known keys may be null (the other keys are
// unaffected by the new one); a look-alike unknown key is skipped, not stored.
func TestLastStationDoesNotChangeTheOtherSettings(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	if r := e.syncOK(tok, req(nil, changes("settings", setting("last_station_x", nil, nowMS, "d")))); len(r.Changes.Settings) != 0 {
		t.Errorf("unknown look-alike key stored: %+v", r.Changes.Settings)
	}
	e.wantError(e.syncCall(tok, req(nil, changes("settings", setting("playback_speed", nil, nowMS, "d")))), 400, "invalid_request")
	r := e.syncOK(tok, req(nil, changes("settings", setting("playback_speed", 1.5, nowMS, "d"), setting("last_station", nil, nowMS, "d"))))
	if len(r.Changes.Settings) != 2 {
		t.Errorf("settings: %+v", r)
	}
}

func TestLastStationOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, changes("settings", setting("last_station", lastStation(), nowMS, "phone"))))
	if r := e.syncOK(tablet, req(nil, nil)); len(r.Changes.Settings) != 1 || r.Changes.Settings[0]["value"].(map[string]any)["name"] != "RAC1" {
		t.Fatalf("station: %+v", r)
	}
	e.syncOK(tablet, req("1", changes("settings", setting("last_station", nil, nowMS+1, "tablet"))))
	r := e.syncOK(phone, req("1", nil))
	if len(r.Changes.Settings) != 1 || r.Changes.Settings[0]["value"] != nil {
		t.Fatalf("clear on Postgres: %+v", r)
	}
	if body := e.syncCall(phone, req("0", nil)).Body.String(); !strings.Contains(body, `"value":null`) {
		t.Errorf("stored null not returned: %s", body)
	}
}
