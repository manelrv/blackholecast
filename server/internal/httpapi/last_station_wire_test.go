package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

func TestLastStationWireDifferential(t *testing.T) {
	e := pgEnv(t)
	tok := e.signIn("wire@example.com", "device").AccessToken
	before := e.syncCall(tok, req(nil, nil)).Body.String()
	capable := strings.Contains(before, `"last_station"`)
	const absent = "changes.settings[0] needs key, value, updated_at and device_id"
	const invalid = "changes.settings[0]: unknown key or a value that is not valid for it"
	check := func(key string, value any, omit bool, msg string) {
		t.Helper()
		row := setting(key, value, nowMS, "device")
		if omit {
			delete(row, "value")
		}
		rec := e.syncCall(tok, req(nil, changes("settings", row, setting("skip_back_seconds", 30, nowMS, "device"))))
		want := fmt.Sprintf("{\"error\":{\"code\":\"invalid_request\",\"message\":%q}}\n", msg)
		if rec.Code != 400 || rec.Body.String() != want {
			t.Fatalf("%s: %d %q want 400 %q", key, rec.Code, rec.Body.String(), want)
		}
		if got := e.syncCall(tok, req(nil, nil)).Body.String(); got != before {
			t.Fatalf("rejected update changed pull: %s", got)
		}
	}
	for _, key := range []string{"playback_speed", "skip_back_seconds", "skip_forward_seconds", "autoplay_queue", "continue_with_podcast", "headset_buttons", "default_episode_sort"} {
		check(key, nil, false, absent)
		check(key, nil, true, absent)
	}
	// An unknown key without a value is still refused; with a null value it
	// is skipped (sync_unknown_setting_test.go).
	check("unknown", nil, true, absent)
	check("last_station", nil, true, absent)
	value := map[string]any{"hls": true, "id": "s", "stream_url": "http://radio.example/live", "name": "S", "played_at": 0, "languages": []string{}, "added": "ignored"}
	if !capable {
		check("last_station", value, false, invalid)
		check("last_station", nil, false, absent)
		return
	}
	bad := map[string]any{}
	for k, v := range value {
		bad[k] = v
	}
	bad["stream_url"] = "https://user:pass@radio.example/live"
	check("last_station", bad, false, invalid)
	e.syncOK(tok, req(nil, changes("settings", setting("last_station", value, nowMS, "a"))))
	e.syncOK(tok, req(nil, changes("settings", setting("last_station", nil, nowMS, "z"))))
	e.syncOK(tok, req(nil, changes("settings", setting("last_station", value, nowMS, "m"))))
	want := `"settings":[{"key":"last_station","value":null,"updated_at":`
	if got := e.syncCall(tok, req(nil, nil)).Body.String(); !strings.Contains(got, want) || !strings.Contains(got, `"device_id":"z"`) {
		t.Fatalf("tie winner: %s", got)
	}
	value["played_at"] = 1
	e.syncOK(tok, req(nil, changes("settings", setting("last_station", value, nowMS+1, "a"))))
	got := e.syncCall(tok, req(nil, nil)).Body.String()
	for _, piece := range []string{`"favicon": null`, `"country_code": null`, `"played_at": 1`} {
		if !strings.Contains(got, strings.ReplaceAll(piece, ": ", ":")) {
			t.Errorf("missing %s: %s", piece, got)
		}
	}
	if strings.Contains(got, `"added"`) {
		t.Errorf("unknown field not stripped: %s", got)
	}
}
