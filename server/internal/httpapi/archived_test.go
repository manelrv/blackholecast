package httpapi_test

import (
	"fmt"
	"testing"
)

// epJSON is a raw episode_state item; extra is spliced in as `,"archived":...`.
func epJSON(guid string, at int64, dev, extra string) string {
	return fmt.Sprintf(`{"feed_url":%q,"guid":%q,"position_ms":10,"played":false,"played_at":null,"updated_at":%d,"device_id":%q%s}`,
		feed, guid, at, dev, extra)
}

func epBody(items ...string) string {
	s := ""
	for i, it := range items {
		if i > 0 {
			s += ","
		}
		s += it
	}
	return `{"changes":{"episode_states":[` + s + `]}}`
}

func TestSyncEpisodeStateArchivedRoundTrips(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "phone").AccessToken
	e.syncOK(tok, epBody(
		epJSON("yes", nowMS, "phone", `,"archived":true`),
		epJSON("no", nowMS, "phone", `,"archived":false`),
		epJSON("omitted", nowMS, "phone", ``),
	))
	other := e.signIn("a@example.com", "tablet").AccessToken
	r := e.syncOK(other, req(nil, nil))
	if len(r.Changes.EpisodeStates) != 3 {
		t.Fatalf("episode states = %v", r.Changes.EpisodeStates)
	}
	for i, want := range []bool{true, false, false} {
		got, has := r.Changes.EpisodeStates[i]["archived"]
		if !has || got != want {
			t.Errorf("item %d archived = %v (present %v), want %v", i, got, has, want)
		}
	}
}

func TestSyncEpisodeStateArchivedIsAlwaysInTheResponse(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "phone").AccessToken
	r := e.syncOK(tok, req(nil, changes("episode_states", ep(feed, "g", 1, nowMS, "phone"))))
	if v, has := r.Changes.EpisodeStates[0]["archived"]; !has || v != false {
		t.Errorf("archived = %v (present %v), want false", v, has)
	}
}

func TestSyncEpisodeStateArchivedRefusesNullAndNonBooleans(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "phone").AccessToken
	for name, extra := range map[string]string{
		"null":    `,"archived":null`,
		"string":  `,"archived":"true"`,
		"number":  `,"archived":1`,
		"array":   `,"archived":[]`,
		"object":  `,"archived":{}`,
		"string2": `,"archived":"false"`,
	} {
		t.Run(name, func(t *testing.T) {
			sub := `{"feed_url":"https://good.example/rss","title":"t","added_at":0,"removed":false,"updated_at":1,"device_id":"d"}`
			body := `{"changes":{"subscriptions":[` + sub + `],"episode_states":[` + epJSON("g", nowMS, "phone", extra) + `]}}`
			e.wantError(e.syncCall(tok, body), 400, "invalid_request")
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.EpisodeStates) != 0 || len(r.Changes.Subscriptions) != 0 {
		t.Errorf("a refused request changed the account: %+v", r)
	}
	// A case variant is not the key: it is ignored, archived stays false.
	e.syncOK(tok, epBody(epJSON("up", nowMS, "phone", `,"ARCHIVED":true`)))
	r := e.syncOK(tok, req(nil, nil))
	if len(r.Changes.EpisodeStates) != 1 || r.Changes.EpisodeStates[0]["archived"] != false {
		t.Errorf("case variant: %v", r.Changes.EpisodeStates)
	}
}

// archived travels with position and played: the newer item wins whole, and a
// newer item without the field (an older app) writes false.
func TestSyncEpisodeStateArchivedMergesWithTheItem(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, epBody(epJSON("g", nowMS, "phone", `,"archived":true`)))
	// An older item loses and gets the archived one back.
	r := e.syncOK(tablet, epBody(epJSON("g", nowMS-10, "tablet", `,"archived":false`)))
	if len(r.Changes.EpisodeStates) != 1 || r.Changes.EpisodeStates[0]["archived"] != true || r.Changes.EpisodeStates[0]["device_id"] != "phone" {
		t.Fatalf("loser got %v", r.Changes.EpisodeStates)
	}
	// A newer item without the field (older app) wins and clears archived.
	e.syncOK(tablet, epBody(epJSON("g", nowMS+1, "tablet", ``)))
	r = e.syncOK(phone, req("1", nil))
	if len(r.Changes.EpisodeStates) != 1 || r.Changes.EpisodeStates[0]["archived"] != false || r.Changes.EpisodeStates[0]["device_id"] != "tablet" {
		t.Fatalf("after the newer item without the field: %v", r.Changes.EpisodeStates)
	}
	// A newer archive together with a played state and position wins whole.
	e.syncOK(phone, epBody(`{"feed_url":"`+feed+`","guid":"g","position_ms":777,"played":true,"played_at":5,"updated_at":`+fmt.Sprint(nowMS+2)+`,"device_id":"phone","archived":true}`))
	r = e.syncOK(tablet, req("2", nil))
	got := r.Changes.EpisodeStates[0]
	if len(r.Changes.EpisodeStates) != 1 || got["archived"] != true || got["played"] != true || got["position_ms"] != float64(777) {
		t.Errorf("whole-item win: %v", got)
	}
}
