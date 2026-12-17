package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

// ---- the radio_favourite kind (live radio, D52) ----

const radioID = "8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64"

func radioFav(id, name string, pos int64, removed bool, at int64, dev string) syncItem {
	return syncItem{"station_id": id, "name": name, "stream_url": "https://radio.example/live.mp3", "favicon": "https://radio.example/logo.png",
		"country_code": "ES", "languages": []string{"ca", "catalan"}, "hls": false, "position": pos, "removed": removed, "updated_at": at, "device_id": dev}
}

func radioBase() syncItem { return radioFav(radioID, "RAC1", 0, false, nowMS, "d") }

func TestRadioFavouriteRoundTripsWithItsExactWireShape(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	bare := radioFav("curated:flaix", "Flaix FM — café 🎧", 1, true, nowMS, "phone")
	bare["favicon"], bare["country_code"], bare["languages"], bare["hls"] = nil, nil, []string{}, true
	r := e.syncOK(phone, req(nil, changes("radio_favourite", radioFav(radioID, "RAC1", 0, false, nowMS, "phone"), bare)))
	if r.Cursor != "2" || r.More || len(r.Changes.RadioFavourite) != 2 {
		t.Fatalf("response = %+v", r)
	}
	body := e.syncCall(tablet, req(nil, nil)).Body.String()
	want := fmt.Sprintf(`"radio_favourite":[{"station_id":%q,"name":"RAC1","stream_url":"https://radio.example/live.mp3","favicon":"https://radio.example/logo.png","country_code":"ES","languages":["ca","catalan"],"hls":false,"position":0,"removed":false,"updated_at":%d,"device_id":"phone"},`+
		`{"station_id":"curated:flaix","name":"Flaix FM — café 🎧","stream_url":"https://radio.example/live.mp3","favicon":null,"country_code":null,"languages":[],"hls":true,"position":1,"removed":true,"updated_at":%d,"device_id":"phone"}]}}`, radioID, nowMS, nowMS)
	if !strings.HasSuffix(strings.TrimSpace(body), want) {
		t.Errorf("wire shape:\n%s\nwant suffix\n%s", body, want)
	}
}

func TestRadioFavouriteIsLastWriterWinsAndTombstoned(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("radio_favourite", radioBase())))
	if r := e.syncOK(tok, req("1", changes("radio_favourite", radioFav(radioID, "Old", 5, false, nowMS-1, "d")))); r.Cursor != "1" || len(r.Changes.RadioFavourite) != 0 {
		t.Fatalf("older stamp applied: %+v", r)
	}
	r := e.syncOK(tok, req("1", changes("radio_favourite", radioFav(radioID, "RAC1", 3, true, nowMS+1, "d"))))
	if len(r.Changes.RadioFavourite) != 1 || r.Changes.RadioFavourite[0]["removed"] != true || r.Changes.RadioFavourite[0]["position"] != float64(3) || r.Cursor != "2" {
		t.Fatalf("tombstone: %+v", r)
	}
}

func TestRadioFavouriteValidation(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	with := func(k string, v any) syncItem {
		it := radioBase()
		if v == nil {
			delete(it, k)
		} else {
			it[k] = v
		}
		return it
	}
	long := strings.Repeat("a", 2049)
	manyLangs := make([]string, 11)
	for i := range manyLangs {
		manyLangs[i] = "ca"
	}
	bad := map[string]syncItem{
		"no station id":        with("station_id", nil),
		"empty station id":     with("station_id", ""),
		"station id over 128":  with("station_id", strings.Repeat("a", 129)),
		"station id control":   with("station_id", "a\nb"),
		"no name":              with("name", nil),
		"empty name":           with("name", ""),
		"name over 200":        with("name", strings.Repeat("é", 201)),
		"name with NUL":        with("name", "a\x00b"),
		"no stream url":        with("stream_url", nil),
		"ftp stream":           with("stream_url", "ftp://radio.example/live"),
		"file stream":          with("stream_url", "file:///etc/passwd"),
		"javascript stream":    with("stream_url", "javascript:alert(1)"),
		"stream no host":       with("stream_url", "https:///live"),
		"stream credentials":   with("stream_url", "https://user:pw@radio.example/live"),
		"stream with space":    with("stream_url", "https://radio.example/a b"),
		"stream over 2048":     with("stream_url", "https://radio.example/"+long),
		"favicon ftp":          with("favicon", "ftp://radio.example/logo.png"),
		"favicon data":         with("favicon", "data:image/png;base64,AAAA"),
		"favicon over 2048":    with("favicon", "https://radio.example/"+long),
		"favicon number":       with("favicon", 1),
		"country lower":        with("country_code", "es"),
		"country three":        with("country_code", "ESP"),
		"country empty":        with("country_code", ""),
		"country number":       with("country_code", 34),
		"no languages":         with("languages", nil),
		"languages string":     with("languages", "ca"),
		"languages number":     with("languages", []any{1}),
		"language empty":       with("languages", []string{""}),
		"language over 32":     with("languages", []string{strings.Repeat("a", 33)}),
		"language control":     with("languages", []string{"c\ta"}),
		"too many languages":   with("languages", manyLangs),
		"no hls":               with("hls", nil),
		"hls string":           with("hls", "false"),
		"no position":          with("position", nil),
		"negative position":    with("position", -1),
		"fractional position":  with("position", 1.5),
		"position over 2^53-1": with("position", int64(1)<<53),
		"no removed":           with("removed", nil),
		"no updated_at":        with("updated_at", nil),
		"negative updated_at":  with("updated_at", -1),
		"no device":            with("device_id", nil),
		"empty device":         with("device_id", ""),
		"device over 64":       with("device_id", strings.Repeat("d", 65)),
		// Keys match exactly: a case variant is an unknown key, so the field is missing.
		"upper case key": func() syncItem { it := radioBase(); it["NAME"] = it["name"]; delete(it, "name"); return it }(),
		"camel case key": func() syncItem {
			it := radioBase()
			it["streamUrl"] = it["stream_url"]
			delete(it, "stream_url")
			return it
		}(),
	}
	for name, item := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, changes("radio_favourite", item)))
			e.wantError(rec, 400, "invalid_request")
			if b := rec.Body.String(); !strings.Contains(b, "radio_favourite[0]") && !strings.Contains(b, "body must be a JSON object") {
				t.Errorf("message does not name the item: %s", b)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	// The limits themselves are valid, and so are http URLs, an omitted
	// favicon and country, and keys the server does not know.
	edge := radioFav(strings.Repeat("a", 128), strings.Repeat("é", 200), 1<<53-1, false, nowMS, strings.Repeat("d", 64))
	edge["stream_url"] = "HTTP://radio.example/" + long[:2048-len("HTTP://radio.example/")]
	edge["favicon"] = "http://radio.example/logo.png"
	edge["languages"] = []string{strings.Repeat("a", 32), "ca", "es", "en", "fr", "de", "it", "pt", "nl", "sv"}
	omitted := radioFav("curated:x", "X", 0, false, nowMS, "d")
	delete(omitted, "favicon")
	delete(omitted, "country_code")
	omitted["extra"] = "ignored"
	if r := e.syncOK(tok, req(nil, changes("radio_favourite", edge, omitted))); len(r.Changes.RadioFavourite) != 2 {
		t.Errorf("valid items: %+v", r)
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Changes.RadioFavourite[1]["favicon"] != nil || r.Changes.RadioFavourite[1]["country_code"] != nil {
		t.Errorf("omitted favicon and country are not null: %+v", r.Changes.RadioFavourite[1])
	}
}

// A null where a list or a flag is required is a refusal, and a null body for
// the kind is too (the rules of every other list).
func TestRadioFavouriteListMustNotBeNull(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.syncCall(tok, `{"changes":{"radio_favourite":null}}`), 400, "invalid_request")
}

func TestRadioFavouriteCountsInTheRequestLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	items := make([]syncItem, 1001)
	for i := range items {
		items[i] = radioFav(fmt.Sprintf("curated:s%d", i), "S", int64(i), false, nowMS, "d")
	}
	e.wantError(e.syncCall(tok, req(nil, changes("radio_favourite", items...))), 400, "invalid_request")
	if r := e.syncOK(tok, req(nil, changes("radio_favourite", items[:1000]...))); len(r.Changes.RadioFavourite) != 500 || !r.More {
		t.Errorf("1000 items: %d changes, more %v", len(r.Changes.RadioFavourite), r.More)
	}
}

// The favourites are listed after the episode orders, and the capability tells
// a client the server stores them.
func TestSyncResponseAdvertisesRadioFavourite(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	if body := e.syncCall(tok, req(nil, nil)).Body.String(); !strings.Contains(body, `"capabilities":["episode_sort","radio_favourite","last_station"]`) {
		t.Errorf("no capability in %s", body)
	}
}
