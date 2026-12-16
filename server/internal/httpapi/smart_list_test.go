package httpapi_test

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

const slID = "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10"

// slDef is a valid definition with every key present.
func slDef(kv ...any) syncItem {
	return histWith(syncItem{
		"podcasts": nil, "states": []string{"unplayed", "in_progress"}, "downloaded_only": false, "include_archived": false,
		"min_minutes": nil, "max_minutes": nil, "published_within_days": nil, "include_words": []string{}, "exclude_words": []string{},
		"sort": "newest", "limit": nil, "auto_download": false, "keep": nil, "notify_new": false,
	}, kv...)
}

func smartList(id, name string, def any, removed bool, at int64, dev string) syncItem {
	return syncItem{"id": id, "name": name, "colour": "sky", "definition": def, "removed": removed, "updated_at": at, "device_id": dev}
}

func slWith(it syncItem, kv ...any) syncItem { return histWith(it, kv...) }

func slBase() syncItem { return smartList(slID, "Commute", slDef(), false, nowMS, "d") }

func TestSmartListRoundTripsCanonically(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	def := slDef("podcasts", []string{feed, "http://other.example/rss"}, "states", []string{"unplayed"}, "downloaded_only", true,
		"min_minutes", 5, "max_minutes", 60, "published_within_days", 30, "include_words", []string{"Café", "news"}, "exclude_words", []string{"ad"},
		"sort", "shortest", "limit", 25, "auto_download", true, "keep", 3, "notify_new", true)
	r := e.syncOK(phone, req(nil, changes("smart_list", smartList(slID, "Commute", def, false, nowMS, "phone"))))
	if r.Cursor != "1" || len(r.Changes.SmartList) != 1 {
		t.Fatalf("%+v", r)
	}
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"smart_list":[{"id":%q,"name":"Commute","colour":"sky","definition":{"podcasts":[%q,"http://other.example/rss"],"states":["unplayed"],`+
		`"downloaded_only":true,"include_archived":false,"min_minutes":5,"max_minutes":60,"published_within_days":30,"include_words":["Café","news"],`+
		`"exclude_words":["ad"],"sort":"shortest","limit":25,"auto_download":true,"keep":3,"notify_new":true},"removed":false,"updated_at":%d,"device_id":"phone"}],"bookmark":[],"folder":[],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}`,
		slID, feed, nowMS)
	if !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %s\nwant it to contain %s", rec.Body, want)
	}
}

// Key order and spacing of the request do not matter: the definition comes back in one form.
func TestSmartListDefinitionIsReturnedInCanonicalForm(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	raw := fmt.Sprintf(`{"changes":{"smart_list":[{"device_id":"d","updated_at":%d,"removed":false,"definition":{ "notify_new" : false,"keep":null,"auto_download":false,"limit":null,`+
		`"sort":"oldest","exclude_words":[],"include_words":[],"published_within_days":null,"max_minutes":null,"min_minutes":0.0,"include_archived":true,"downloaded_only":false,`+
		`"states":["played"],"podcasts":null},"colour":"rose","name":"N","id":%q}]}}`, nowMS, slID)
	rec := e.syncCall(tok, raw)
	if rec.Code != 200 {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	rec = e.syncCall(tok, req(nil, nil))
	want := `"definition":{"podcasts":null,"states":["played"],"downloaded_only":false,"include_archived":true,"min_minutes":0,"max_minutes":null,` +
		`"published_within_days":null,"include_words":[],"exclude_words":[],"sort":"oldest","limit":null,"auto_download":false,"keep":null,"notify_new":false}`
	if !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %s\nwant it to contain %s", rec.Body, want)
	}
}

func TestSmartListLastWriterWins(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("smart_list", smartList(slID, "first", slDef(), false, nowMS, "b"))))
	for _, it := range []syncItem{smartList(slID, "x", slDef(), false, nowMS-1, "z"), smartList(slID, "x", slDef(), false, nowMS, "b"), smartList(slID, "x", slDef(), false, nowMS, "A")} {
		r := e.syncOK(tok, req(nil, changes("smart_list", it)))
		if r.Cursor != "1" || len(r.Changes.SmartList) != 1 || r.Changes.SmartList[0]["name"] != "first" {
			t.Fatalf("loser %v: %+v", it, r)
		}
	}
	r := e.syncOK(tok, req("1", changes("smart_list", smartList(slID, "second", slDef("sort", "longest"), false, nowMS, "c"))))
	if r.Cursor != "2" || len(r.Changes.SmartList) != 1 || r.Changes.SmartList[0]["name"] != "second" || r.Changes.SmartList[0]["device_id"] != "c" {
		t.Fatalf("greater device id: %+v", r)
	}
	// Whole item: the older definition never survives next to a newer name.
	def := r.Changes.SmartList[0]["definition"].(map[string]any)
	if def["sort"] != "longest" {
		t.Errorf("definition = %v", def)
	}
	r = e.syncOK(tok, req("2", changes("smart_list", smartList(slID, "third", slDef(), false, nowMS+1, "a"))))
	if r.Cursor != "3" || r.Changes.SmartList[0]["name"] != "third" || r.Changes.SmartList[0]["definition"].(map[string]any)["sort"] != "newest" {
		t.Fatalf("newer: %+v", r)
	}
}

func TestSmartListTombstone(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, changes("smart_list", smartList(slID, "L", slDef(), false, nowMS, "phone"))))
	r := e.syncOK(tablet, req("1", changes("smart_list", smartList(slID, "L", slDef(), true, nowMS+1, "tablet"))))
	if r.Cursor != "2" || len(r.Changes.SmartList) != 1 || r.Changes.SmartList[0]["removed"] != true {
		t.Fatalf("tombstone: %+v", r)
	}
	// An older edit does not resurrect it; a newer one does.
	r = e.syncOK(phone, req("2", changes("smart_list", smartList(slID, "L2", slDef(), false, nowMS, "phone"))))
	if r.Cursor != "2" || len(r.Changes.SmartList) != 0 {
		t.Fatalf("older edit applied: %+v", r)
	}
	if all := e.syncOK(phone, req(nil, nil)); len(all.Changes.SmartList) != 1 || all.Changes.SmartList[0]["removed"] != true {
		t.Fatalf("full pull: %+v", all.Changes.SmartList)
	}
	r = e.syncOK(phone, req("2", changes("smart_list", smartList(slID, "L2", slDef(), false, nowMS+2, "phone"))))
	if r.Cursor != "3" || r.Changes.SmartList[0]["removed"] != false || r.Changes.SmartList[0]["name"] != "L2" {
		t.Fatalf("recreate: %+v", r)
	}
}

func TestSmartListRejectsInvalidItemsAndAppliesNothing(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	good := sub("https://good.example/rss", "good", nowMS, "d")
	base := slBase()
	without := func(field string) syncItem {
		c := syncItem{}
		for k, v := range base {
			if k != field {
				c[k] = v
			}
		}
		return c
	}
	defWithout := func(field string) syncItem {
		d := syncItem{}
		for k, v := range slDef() {
			if k != field {
				d[k] = v
			}
		}
		return slWith(base, "definition", d)
	}
	d := func(kv ...any) syncItem { return slWith(base, "definition", slDef(kv...)) }
	long := func(n int) string { return strings.Repeat("a", n) }
	words := func(n int) []string {
		w := make([]string, n)
		for i := range w {
			w[i] = fmt.Sprint("w", i)
		}
		return w
	}
	urls := func(n int) []string {
		u := make([]string, n)
		for i := range u {
			u[i] = fmt.Sprintf("https://f.example/%d", i)
		}
		return u
	}
	longURLs := func(n int) []string { // n URLs of 2048 bytes: over 64 KiB for n >= 33, still within the 500 limit
		u := make([]string, n)
		for i := range u {
			u[i] = fmt.Sprintf("https://f.example/%d/", i) + long(2048-len(fmt.Sprintf("https://f.example/%d/", i)))
		}
		return u
	}
	bad := map[string]syncItem{
		"missing id":         without("id"),
		"missing name":       without("name"),
		"missing colour":     without("colour"),
		"missing definition": without("definition"),
		"missing removed":    without("removed"),
		"missing updated_at": without("updated_at"),
		"missing device_id":  without("device_id"),
		"null definition":    slWith(base, "definition", nil),
		"array definition":   slWith(base, "definition", []int{1}),
		"string definition":  slWith(base, "definition", "{}"),
		"empty definition":   slWith(base, "definition", syncItem{}),
		"null name":          slWith(base, "name", nil),
		"number removed":     slWith(base, "removed", 1),

		"id not a uuid":         slWith(base, "id", "not-a-uuid"),
		"id upper case":         slWith(base, "id", strings.ToUpper(slID)),
		"id without hyphens":    slWith(base, "id", strings.ReplaceAll(slID, "-", "")),
		"id braces":             slWith(base, "id", "{"+slID+"}"),
		"id urn":                slWith(base, "id", "urn:uuid:"+slID),
		"id empty":              slWith(base, "id", ""),
		"id trailing space":     slWith(base, "id", slID+" "),
		"id non hex":            slWith(base, "id", "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a1g"),
		"name empty":            slWith(base, "name", ""),
		"name 81 characters":    slWith(base, "name", strings.Repeat("é", 81)),
		"name newline":          slWith(base, "name", "a\nb"),
		"name NUL":              slWith(base, "name", "a\u0000b"),
		"name tab":              slWith(base, "name", "a\tb"),
		"colour unknown":        slWith(base, "colour", "amber"),
		"colour upper case":     slWith(base, "colour", "Sky"),
		"colour empty":          slWith(base, "colour", ""),
		"colour hex":            slWith(base, "colour", "#aabbcc"),
		"colour number":         slWith(base, "colour", 1),
		"empty device":          slWith(base, "device_id", ""),
		"device too long":       slWith(base, "device_id", long(65)),
		"negative updated_at":   slWith(base, "updated_at", -1),
		"fractional updated_at": slWith(base, "updated_at", 1.5),

		"unknown definition key":      d("future", 1),
		"case-variant definition key": d("PODCASTS", nil),
		"missing podcasts":            defWithout("podcasts"),
		"missing states":              defWithout("states"),
		"missing downloaded_only":     defWithout("downloaded_only"),
		"missing include_archived":    defWithout("include_archived"),
		"missing min_minutes":         defWithout("min_minutes"),
		"missing max_minutes":         defWithout("max_minutes"),
		"missing published_within":    defWithout("published_within_days"),
		"missing include_words":       defWithout("include_words"),
		"missing exclude_words":       defWithout("exclude_words"),
		"missing sort":                defWithout("sort"),
		"missing limit":               defWithout("limit"),
		"missing auto_download":       defWithout("auto_download"),
		"missing keep":                defWithout("keep"),
		"missing notify_new":          defWithout("notify_new"),

		"podcasts empty":             d("podcasts", []string{}),
		"podcasts 501":               d("podcasts", urls(501)),
		"podcasts string":            d("podcasts", feed),
		"podcasts credentials":       d("podcasts", []string{"https://u:p@f.example/rss"}),
		"podcasts not http":          d("podcasts", []string{"ftp://f.example/rss"}),
		"podcasts no host":           d("podcasts", []string{"https:///rss"}),
		"podcasts empty url":         d("podcasts", []string{""}),
		"podcasts unicode space":     d("podcasts", []string{"https://example.com/a\u00a0b"}),
		"podcasts control":           d("podcasts", []string{"https://example.com/a\u0001b"}),
		"podcasts ascii space":       d("podcasts", []string{"https://example.com/a b"}),
		"podcasts too long":          d("podcasts", []string{"https://f.example/" + long(2040)}),
		"podcasts null entry":        d("podcasts", []any{nil}),
		"podcasts number entry":      d("podcasts", []any{1}),
		"states null":                d("states", nil),
		"states empty":               d("states", []string{}),
		"states unknown":             d("states", []string{"done"}),
		"states duplicate":           d("states", []string{"played", "played"}),
		"states upper case":          d("states", []string{"Played"}),
		"states four":                d("states", []string{"unplayed", "in_progress", "played", "played"}),
		"states string":              d("states", "played"),
		"downloaded_only null":       d("downloaded_only", nil),
		"downloaded_only string":     d("downloaded_only", "true"),
		"downloaded_only number":     d("downloaded_only", 1),
		"include_archived null":      d("include_archived", nil),
		"include_archived string":    d("include_archived", "false"),
		"min_minutes negative":       d("min_minutes", -1),
		"min_minutes 1441":           d("min_minutes", 1441),
		"min_minutes fractional":     d("min_minutes", 1.5),
		"min_minutes string":         d("min_minutes", "5"),
		"max_minutes negative":       d("max_minutes", -1),
		"max_minutes 1441":           d("max_minutes", 1441),
		"max_minutes fractional":     d("max_minutes", 0.5),
		"min greater than max":       d("min_minutes", 30, "max_minutes", 29),
		"published 0":                d("published_within_days", 0),
		"published 3651":             d("published_within_days", 3651),
		"published fractional":       d("published_within_days", 1.5),
		"include_words null":         d("include_words", nil),
		"include_words 21":           d("include_words", words(21)),
		"include_words empty entry":  d("include_words", []string{""}),
		"include_words 41 chars":     d("include_words", []string{strings.Repeat("é", 41)}),
		"include_words control":      d("include_words", []string{"a\nb"}),
		"include_words NUL":          d("include_words", []string{"a\u0000"}),
		"include_words number entry": d("include_words", []any{1}),
		"exclude_words null":         d("exclude_words", nil),
		"exclude_words 21":           d("exclude_words", words(21)),
		"exclude_words empty entry":  d("exclude_words", []string{""}),
		"exclude_words 41 chars":     d("exclude_words", []string{long(41)}),
		"exclude_words control":      d("exclude_words", []string{"\u0007"}),
		"sort unknown":               d("sort", "random"),
		"sort upper case":            d("sort", "Newest"),
		"sort null":                  d("sort", nil),
		"sort number":                d("sort", 1),
		"limit 0":                    d("limit", 0),
		"limit 501":                  d("limit", 501),
		"limit fractional":           d("limit", 1.5),
		"limit string":               d("limit", "5"),
		"auto_download null":         d("auto_download", nil),
		"auto_download string":       d("auto_download", "true"),
		"keep 0":                     d("keep", 0, "auto_download", true),
		"keep 101":                   d("keep", 101),
		"keep fractional":            d("keep", 2.5),
		"keep missing with auto":     d("auto_download", true),
		"notify_new null":            d("notify_new", nil),
		"notify_new string":          d("notify_new", "yes"),

		"definition over 64 KiB": d("podcasts", longURLs(40)),
	}
	for name, it := range bad {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, map[string]any{"subscriptions": []syncItem{good}, "smart_list": []syncItem{it}}))
			e.wantError(rec, 400, "invalid_request")
			if strings.Contains(rec.Body.String(), "u:p@") {
				t.Errorf("message repeats a value: %s", rec.Body)
			}
		})
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.Subscriptions) != 0 || len(r.Changes.SmartList) != 0 {
		t.Fatalf("a refused request changed the account: %+v", r)
	}
	ok := map[string]syncItem{
		"every colour mist":        slWith(base, "colour", "mist"),
		"every colour sage":        slWith(base, "colour", "sage"),
		"every colour sand":        slWith(base, "colour", "sand"),
		"every colour rose":        slWith(base, "colour", "rose"),
		"every colour violet":      slWith(base, "colour", "violet"),
		"name 80 characters":       slWith(base, "name", strings.Repeat("é", 80)),
		"name with emoji":          slWith(base, "name", "🎧 Morning"),
		"500 podcasts":             d("podcasts", urls(500)),
		"zero width non-joiner ok": d("podcasts", []string{"https://f.example/ok\u200c"}),
		"url token in query":       d("podcasts", []string{"https://f.example/rss?token=abc"}),
		"2048 byte url":            d("podcasts", []string{"https://f.example/" + long(2048-len("https://f.example/"))}),
		"all three states":         d("states", []string{"played", "unplayed", "in_progress"}),
		"minutes 0 and 1440":       d("min_minutes", 0, "max_minutes", 1440),
		"min equals max":           d("min_minutes", 10, "max_minutes", 10),
		"only min":                 d("min_minutes", 1440),
		"only max":                 d("max_minutes", 0),
		"published 1":              d("published_within_days", 1),
		"published 3650":           d("published_within_days", 3650),
		"20 words each":            d("include_words", words(20), "exclude_words", words(20)),
		"40 char word":             d("include_words", []string{strings.Repeat("é", 40)}),
		"duplicate words":          d("include_words", []string{"a", "a"}),
		"limit 1":                  d("limit", 1),
		"limit 500":                d("limit", 500),
		"keep 1 with auto":         d("auto_download", true, "keep", 1),
		"keep 100 with auto":       d("auto_download", true, "keep", 100),
		"keep without auto":        d("keep", 5),
		"every sort longest":       d("sort", "longest"),
		"every sort oldest":        d("sort", "oldest"),
		"every sort shortest":      d("sort", "shortest"),
		"removed true":             slWith(base, "removed", true),
		"zero updated_at":          slWith(base, "updated_at", 0),
		"64 char device":           slWith(base, "device_id", strings.Repeat("é", 64)),
	}
	i := 0
	for name, it := range ok {
		i++
		it = slWith(it, "id", fmt.Sprintf("00000000-0000-4000-8000-%012d", i))
		t.Run("accepted: "+name, func(t *testing.T) {
			if rec := e.syncCall(tok, req(nil, map[string]any{"smart_list": []syncItem{it}})); rec.Code != 200 {
				t.Errorf("= %d %s", rec.Code, rec.Body)
			}
		})
	}
}

// A definition of exactly 64 KiB (as sent) is the largest accepted.
func TestSmartListDefinitionSizeBound(t *testing.T) {
	const open = `{"podcasts":null,"states":["played"],"downloaded_only":false,"include_archived":false,"min_minutes":null,"max_minutes":null,` +
		`"published_within_days":null,"include_words":[],"exclude_words":[],"sort":"newest","limit":null,"auto_download":false,"keep":null,"notify_new":false`
	body := func(pad int) string {
		def := open + strings.Repeat(" ", pad) + "}"
		return fmt.Sprintf(`{"changes":{"smart_list":[{"id":%q,"name":"n","colour":"sky","definition":%s,"removed":false,"updated_at":1,"device_id":"d"}]}}`, slID, def)
	}
	fit := 65536 - len(open) - 1
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	if rec := e.syncCall(tok, body(fit)); rec.Code != 200 {
		t.Errorf("exactly 64 KiB = %d %s", rec.Code, rec.Body)
	}
	e2 := newEnv(t)
	tok2 := e2.signIn("a@example.com", "d").AccessToken
	e2.wantError(e2.syncCall(tok2, body(fit+1)), 400, "invalid_request")
	if r := e2.syncOK(tok2, req(nil, nil)); r.Cursor != "0" {
		t.Errorf("applied: %+v", r)
	}
}

func TestSmartListItemsCountTowardTheRequestLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	mk := func(n int) []syncItem {
		var its []syncItem
		for i := 0; i < n; i++ {
			its = append(its, smartList(fmt.Sprintf("00000000-0000-4000-8000-%012d", i), "n", slDef(), false, nowMS, "d"))
		}
		return its
	}
	if rec := e.syncCall(tok, req(nil, map[string]any{"smart_list": mk(1001)})); rec.Code != 400 {
		t.Errorf("1001 items = %d, want 400", rec.Code)
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" {
		t.Fatalf("applied: %+v", r)
	}
	if rec := e.syncCall(tok, req(nil, map[string]any{"smart_list": mk(999), "episode_archive": []syncItem{archive(feed, "g", true, nowMS, "d")}})); rec.Code != 200 {
		t.Errorf("1000 items = %d %s", rec.Code, rec.Body)
	}
	e2 := newEnv(t)
	tok2 := e2.signIn("a@example.com", "d").AccessToken
	if rec := e2.syncCall(tok2, req(nil, map[string]any{"smart_list": mk(1000), "episode_archive": []syncItem{archive(feed, "g", true, nowMS, "d")}})); rec.Code != 400 {
		t.Errorf("1001 items with episode archive = %d, want 400", rec.Code)
	}
	if rec := e2.syncCall(tok2, req(nil, map[string]any{"smart_list": mk(1000), "queue": syncItem{"items": []syncItem{}, "updated_at": nowMS, "device_id": "d"}})); rec.Code != 400 {
		t.Errorf("1001 items with the queue = %d, want 400", rec.Code)
	}
}

func TestSmartListAppliedAfterEpisodeArchiveInRequestOrder(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, map[string]any{
		"smart_list":      []syncItem{slBase()},
		"episode_archive": []syncItem{archive(feed, "g", true, nowMS, "d")},
		"subscriptions":   []syncItem{sub(feed, "t", nowMS, "d")},
	}))
	if r.Cursor != "3" || r.Changes.EpisodeArchive[0]["guid"] != "g" || r.Changes.SmartList[0]["id"] != slID {
		t.Fatalf("%+v", r)
	}
	// Seq order: subscription 1, episode archive 2, smart list 3.
	rec := e.syncCall(tok, req("2", nil))
	if !strings.Contains(rec.Body.String(), `"smart_list":[{"id"`) || strings.Contains(rec.Body.String(), `"episode_archive":[{`) {
		t.Errorf("pull after 2: %s", rec.Body)
	}
}

func TestSmartListGoesWithTheAccount(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.syncOK(tok, req(nil, changes("smart_list", slBase())))
	if rec := e.call("DELETE", "/v1/account", nil, bearer(tok)); rec.Code != 204 {
		t.Fatal(rec.Code)
	}
	tok2 := e.signIn("a@example.com", "d").AccessToken
	if r := e.syncOK(tok2, req(nil, nil)); r.Cursor != "0" || len(r.Changes.SmartList) != 0 {
		t.Errorf("re-created account: %+v", r)
	}
}

func TestSmartListKeysMatchExactlyAndNullsAreHandled(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.syncCall(tok, `{"changes":{"smart_list":null}}`), 400, "invalid_request")
	def, _ := json.Marshal(slDef())
	item := fmt.Sprintf(`{"id":%q,"ID":"x","name":"n","NAME":"zz","colour":"sky","definition":%s,"removed":false,"REMOVED":true,"updated_at":1,"device_id":"d","future":1}`, slID, def)
	r := e.syncOK(tok, `{"changes":{"SMART_LIST":null,"smart_list":[`+item+`]}}`)
	if len(r.Changes.SmartList) != 1 || r.Changes.SmartList[0]["name"] != "n" || r.Changes.SmartList[0]["removed"] != false {
		t.Errorf("smart_list = %v", r.Changes.SmartList)
	}
}

func TestSmartListClampsUpdatedAt(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, changes("smart_list", smartList(slID, "n", slDef(), false, nowMS+10*60*1000, "d"))))
	if got := r.Changes.SmartList[0]["updated_at"]; got != float64(nowMS) {
		t.Errorf("updated_at = %v, want clamped to %d", got, nowMS)
	}
}

// Lists are keyed by id: two ids are two items, and one user's id never meets another's.
func TestSmartListsAreKeyedByIDPerUser(t *testing.T) {
	e := newEnv(t)
	a := e.signIn("a@example.com", "d").AccessToken
	b := e.signIn("b@example.com", "d").AccessToken
	other := "11111111-2222-4333-8444-555555555555"
	r := e.syncOK(a, req(nil, changes("smart_list", smartList(slID, "one", slDef(), false, nowMS, "d"), smartList(other, "two", slDef(), false, nowMS, "d"))))
	if r.Cursor != "2" || len(r.Changes.SmartList) != 2 {
		t.Fatalf("%+v", r)
	}
	r = e.syncOK(b, req(nil, changes("smart_list", smartList(slID, "mine", slDef(), false, nowMS-100, "d"))))
	if r.Cursor != "1" || len(r.Changes.SmartList) != 1 || r.Changes.SmartList[0]["name"] != "mine" {
		t.Fatalf("other account: %+v", r)
	}
}

// Existing kinds do not change shape or behaviour next to the new one.
func TestSmartListDoesNotChangeOtherKinds(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	r := e.syncOK(tok, req(nil, map[string]any{
		"subscriptions":   []syncItem{sub(feed, "t", nowMS, "d")},
		"episode_states":  []syncItem{ep(feed, "g", 5, nowMS, "d")},
		"episode_archive": []syncItem{archive(feed, "g", true, nowMS, "d")},
	}))
	if r.Cursor != "3" || len(r.Changes.Subscriptions) != 1 || len(r.Changes.EpisodeStates) != 1 || len(r.Changes.EpisodeArchive) != 1 || len(r.Changes.SmartList) != 0 {
		t.Fatalf("%+v", r)
	}
	// Clients that never send the key still get it, empty.
	rec := e.syncCall(tok, req(nil, nil))
	if !strings.Contains(rec.Body.String(), `"episode_archive":[{"feed_url"`) || !strings.HasSuffix(rec.Body.String(), `],"smart_list":[],"bookmark":[],"folder":[],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}}`+"\n") {
		t.Errorf("response lacks the empty list: %s", rec.Body)
	}
}

// A repeated key is rejected whichever occurrence is valid: decoding into a map would keep the last one.
func TestSmartListRejectsDuplicateDefinitionKeys(t *testing.T) {
	const tail = `"states":["played"],"downloaded_only":false,"include_archived":false,"min_minutes":null,"max_minutes":null,` +
		`"published_within_days":null,"include_words":[],"exclude_words":[],"limit":null,"auto_download":false,"keep":null,"notify_new":false`
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	for name, def := range map[string]string{
		"invalid first":   `{"podcasts":null,"sort":"bogus","sort":"newest",` + tail + `}`,
		"valid first":     `{"podcasts":null,"sort":"newest","sort":"bogus",` + tail + `}`,
		"both valid":      `{"podcasts":null,"sort":"newest","sort":"oldest",` + tail + `}`,
		"extra duplicate": `{"podcasts":null,"sort":"newest","podcasts":null,` + tail + `}`,
	} {
		body := fmt.Sprintf(`{"changes":{"smart_list":[{"id":%q,"name":"n","colour":"sky","definition":%s,"removed":false,"updated_at":1,"device_id":"d"}]}}`, slID, def)
		rec := e.syncCall(tok, body)
		if rec.Code != 400 || errorCode(t, rec) != "invalid_request" {
			t.Errorf("%s: = %d %s, want 400 invalid_request", name, rec.Code, rec.Body)
		}
	}
	if r := e.syncOK(tok, req(nil, nil)); r.Cursor != "0" || len(r.Changes.SmartList) != 0 {
		t.Errorf("applied: %+v", r)
	}
}
