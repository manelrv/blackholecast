package httpapi_test

import (
	"fmt"
	"testing"
)

// An app newer than the server may send a setting key this server does not
// know (T8 of odd/tasks/launch-fixes.md): the item is skipped and the rest of
// the push is applied. A known key with an invalid value still refuses the
// whole request.

func settingKeys(r syncResp) []string {
	var keys []string
	for _, s := range r.Changes.Settings {
		keys = append(keys, s["key"].(string))
	}
	return keys
}

func TestSyncSkipsAnUnknownSettingKeyAndAppliesTheRest(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	body := req(nil, map[string]any{
		"subscriptions": []syncItem{sub(feed, "Show", nowMS, "d")},
		"settings": []syncItem{
			setting("future_setting", map[string]any{"x": 1}, nowMS, "d"),
			setting("skip_back_seconds", 30, nowMS, "d"),
		},
	})
	resp := e.syncOK(tok, body)
	if len(resp.Changes.Subscriptions) != 1 || fmt.Sprint(settingKeys(resp)) != "[skip_back_seconds]" {
		t.Errorf("push answer: subs %d, settings %v", len(resp.Changes.Subscriptions), settingKeys(resp))
	}
	pull := e.syncOK(tok, req(nil, nil))
	if len(pull.Changes.Subscriptions) != 1 || fmt.Sprint(settingKeys(pull)) != "[skip_back_seconds]" {
		t.Errorf("pull: subs %d, settings %v", len(pull.Changes.Subscriptions), settingKeys(pull))
	}
}

func TestSyncRefusesAKnownSettingKeyWithAnInvalidValueEvenNextToAnUnknownOne(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	before := e.syncCall(tok, req(nil, nil)).Body.String()
	rec := e.syncCall(tok, req(nil, map[string]any{
		"subscriptions": []syncItem{sub(feed, "Show", nowMS, "d")},
		"settings": []syncItem{
			setting("future_setting", 1, nowMS, "d"),
			setting("playback_speed", 9, nowMS, "d"),
		},
	}))
	want := "{\"error\":{\"code\":\"invalid_request\",\"message\":\"changes.settings[1]: unknown key or a value that is not valid for it\"}}\n"
	if rec.Code != 400 || rec.Body.String() != want {
		t.Fatalf("got %d %q want 400 %q", rec.Code, rec.Body.String(), want)
	}
	if got := e.syncCall(tok, req(nil, nil)).Body.String(); got != before {
		t.Errorf("a refused request changed the pull: %s", got)
	}
}

func TestSyncStillValidatesTheEnvelopeOfAnUnknownSettingKey(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	for name, it := range map[string]syncItem{
		"negative updated_at": setting("future_setting", 1, -1, "d"),
		"empty device_id":     setting("future_setting", 1, nowMS, ""),
		"no value":            {"key": "future_setting", "updated_at": nowMS, "device_id": "d"},
		"no updated_at":       {"key": "future_setting", "value": 1, "device_id": "d"},
		"no device_id":        {"key": "future_setting", "value": 1, "updated_at": nowMS},
		"no key":              {"value": 1, "updated_at": nowMS, "device_id": "d"},
	} {
		t.Run(name, func(t *testing.T) {
			e.wantError(e.syncCall(tok, req(nil, changes("settings", it))), 400, "invalid_request")
		})
	}
}

func TestSyncOfOnlyUnknownSettingKeysIsAcceptedAndStoresNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	resp := e.syncOK(tok, req(nil, changes("settings",
		setting("future_a", true, nowMS, "d"), setting("future_b", "x", nowMS, "d"))))
	if resp.Cursor != "0" || len(resp.Changes.Settings) != 0 {
		t.Errorf("answer: cursor %s, settings %v", resp.Cursor, resp.Changes.Settings)
	}
	if pull := e.syncOK(tok, req(nil, nil)); pull.Cursor != "0" || len(pull.Changes.Settings) != 0 {
		t.Errorf("pull: cursor %s, settings %v", pull.Cursor, pull.Changes.Settings)
	}
}

func TestSyncCountsSkippedSettingsInTheItemLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	var items []syncItem
	for i := 0; i < 1001; i++ {
		items = append(items, setting(fmt.Sprintf("future_%d", i), 1, nowMS, "d"))
	}
	e.wantError(e.syncCall(tok, req(nil, changes("settings", items...))), 400, "invalid_request")
}

// A newer key may allow null (like last_station does); this server cannot
// tell, so a null value of an unknown key is skipped like any other value. A
// null value of a known key other than last_station is still refused.
func TestSyncSkipsANullValueOfAnUnknownKeyButRefusesItForAKnownKey(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	resp := e.syncOK(tok, req(nil, map[string]any{
		"subscriptions": []syncItem{sub(feed, "Show", nowMS, "d")},
		"settings":      []syncItem{setting("future_nullable", nil, nowMS, "d")},
	}))
	if len(resp.Changes.Subscriptions) != 1 || len(resp.Changes.Settings) != 0 {
		t.Errorf("unknown key with null: subs %d, settings %v", len(resp.Changes.Subscriptions), resp.Changes.Settings)
	}
	before := e.syncCall(tok, req(nil, nil)).Body.String()
	rec := e.syncCall(tok, req(nil, changes("settings", setting("autoplay_queue", nil, nowMS, "d"))))
	want := "{\"error\":{\"code\":\"invalid_request\",\"message\":\"changes.settings[0] needs key, value, updated_at and device_id\"}}\n"
	if rec.Code != 400 || rec.Body.String() != want {
		t.Fatalf("known key with null: got %d %q want 400 %q", rec.Code, rec.Body.String(), want)
	}
	if got := e.syncCall(tok, req(nil, nil)).Body.String(); got != before {
		t.Errorf("a refused request changed the pull: %s", got)
	}
}
