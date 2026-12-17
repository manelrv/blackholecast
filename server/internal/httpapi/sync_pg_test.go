package httpapi_test

import (
	"bytes"
	"context"
	"fmt"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
)

func pgEnv(t *testing.T) *env {
	t.Helper()
	s, err := store.Open(context.Background(), pgtest.SchemaURL(t))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Close)
	return newEnv(t, httpapi.WithStore(s))
}

func TestSyncRoundTripOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, map[string]any{
		"subscriptions":  []syncItem{sub(feed, "Show", nowMS, "phone")},
		"episode_states": []syncItem{ep(feed, "ep1", 4200, nowMS, "phone")},
		"queue":          syncItem{"items": []syncItem{{"feed_url": feed, "guid": "b"}, {"feed_url": feed, "guid": "a"}}, "updated_at": nowMS, "device_id": "phone"},
		"settings": []syncItem{
			setting("playback_speed", 1.25, nowMS, "phone"), setting("skip_back_seconds", 15.0, nowMS, "phone"),
			setting("autoplay_queue", true, nowMS, "phone"), setting("headset_buttons", "episode", nowMS, "phone"),
		},
	}))
	rec := e.syncCall(tablet, req(nil, nil))
	if rec.Code != 200 {
		t.Fatalf("= %d %s", rec.Code, rec.Body)
	}
	body := rec.Body.String()
	for _, want := range []string{`"value":1.25,`, `"value":15,`, `"value":true,`, `"value":"episode",`, `"played_at":null`, `"position_ms":4200`} {
		if !strings.Contains(body, want) {
			t.Errorf("body lacks %s:\n%s", want, body)
		}
	}
	r := decode[syncResp](t, rec)
	items := r.Changes.Queue["items"].([]any)
	if r.Cursor != "7" || len(items) != 2 || items[0].(map[string]any)["guid"] != "b" {
		t.Errorf("cursor %s queue %v", r.Cursor, r.Changes.Queue)
	}
}

func TestSyncRacesAccountDeletionOnPostgres(t *testing.T) {
	e := pgEnv(t)
	for round := 0; round < 5; round++ {
		tok := e.signIn(fmt.Sprintf("race%d@example.com", round), "d").AccessToken
		e.syncOK(tok, req(nil, changes("subscriptions", sub(feed, "t", nowMS, "d"))))
		var wg sync.WaitGroup
		recs := make(chan *httptest.ResponseRecorder, 40)
		for w := 0; w < 4; w++ {
			wg.Go(func() {
				for i := 0; i < 5; i++ {
					recs <- e.syncCall(tok, req(nil, map[string]any{
						"subscriptions":  []syncItem{sub(fmt.Sprintf("https://f%d-%d.example/rss", w, i), "t", nowMS, "d")},
						"episode_states": []syncItem{ep(feed, fmt.Sprintf("g%d-%d", w, i), 1, nowMS, "d")},
					}))
				}
			})
		}
		wg.Go(func() { recs <- e.call("DELETE", "/v1/account", nil, bearer(tok)) })
		wg.Wait()
		close(recs)
		for rec := range recs {
			if rec.Code != 200 && rec.Code != 401 && rec.Code != 204 {
				t.Fatalf("round %d: status %d %s", round, rec.Code, rec.Body)
			}
		}
		e.wantError(e.syncCall(tok, req(nil, nil)), 401, "unauthorized")
	}
	if strings.Contains(e.logs.String(), "store operation failed") {
		t.Errorf("a store operation failed:\n%s", e.logs)
	}
}

func TestHistoryOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, map[string]any{"history": []syncItem{
		hist(feed, "old", 100, nowMS, "phone"), histWith(hist(feed, "new", 900, nowMS, "phone"), "published_at", 5),
	}}))
	if r := e.syncOK(tablet, req(nil, nil)); len(r.Changes.History) != 2 || r.Changes.History[1]["published_at"] != float64(5) || r.Changes.History[0]["published_at"] != nil {
		t.Fatalf("pull: %+v", r.Changes.History)
	}
	far := hist(feed, "far", 9000000000000000, nowMS, "phone")
	r := e.syncOK(tablet, req(nil, changes("history", far)))
	if len(r.Changes.History) != 3 || r.Changes.History[2]["listened_at"] != float64(nowMS+120000) {
		t.Fatalf("far-future listened_at: %+v", r.Changes.History)
	}
}

func TestListeningStatsOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, map[string]any{"listening_stats": []syncItem{
		stat(feed, "2026-11-24", "phone", 100, nowMS), stat(feed, "2026-11-24", "tablet", 900, nowMS),
	}}))
	r := e.syncOK(tablet, req(nil, nil))
	if len(r.Changes.ListeningStats) != 2 || r.Changes.ListeningStats[1]["listened_ms"] != float64(900) || r.Changes.ListeningStats[0]["device_id"] != "phone" {
		t.Fatalf("pull: %+v", r.Changes.ListeningStats)
	}
	const max = 9007199254740991
	big := statWith(stat(feed, "9999-12-31", "phone", max, nowMS), "speed_saved_ms", max, "skip_saved_ms", max)
	r = e.syncOK(tablet, req(nil, changes("listening_stats", big)))
	if len(r.Changes.ListeningStats) != 3 || r.Changes.ListeningStats[2]["skip_saved_ms"] != float64(max) {
		t.Fatalf("max counters: %+v", r.Changes.ListeningStats)
	}
}

func TestEpisodeArchiveOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	e.syncOK(phone, req(nil, map[string]any{
		"episode_states":  []syncItem{ep(feed, "g", 50, nowMS, "phone")},
		"episode_archive": []syncItem{archive(feed, "g", true, nowMS, "phone"), archive(feed, "h", false, nowMS, "phone")},
	}))
	r := e.syncOK(tablet, req(nil, nil))
	if len(r.Changes.EpisodeArchive) != 2 || r.Changes.EpisodeArchive[0]["archived"] != true || r.Changes.EpisodeArchive[1]["archived"] != false || len(r.Changes.EpisodeStates) != 1 {
		t.Fatalf("pull: %+v", r.Changes)
	}
	// A newer unarchive wins; an older archive loses.
	r = e.syncOK(tablet, req("3", changes("episode_archive", archive(feed, "g", false, nowMS+1, "tablet"))))
	if len(r.Changes.EpisodeArchive) != 1 || r.Changes.EpisodeArchive[0]["archived"] != false || r.Cursor != "4" {
		t.Fatalf("unarchive: %+v", r)
	}
	r = e.syncOK(phone, req("4", changes("episode_archive", archive(feed, "g", true, nowMS, "phone"))))
	if r.Cursor != "4" || len(r.Changes.EpisodeArchive) != 0 {
		t.Fatalf("older archive applied: %+v", r)
	}
}

func TestSmartListOnPostgres(t *testing.T) {
	e := pgEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	def := slDef("podcasts", []string{feed}, "include_words", []string{"Café"}, "min_minutes", 5, "limit", 10, "auto_download", true, "keep", 2)
	e.syncOK(phone, req(nil, changes("smart_list", smartList(slID, "Commute", def, false, nowMS, "phone"))))
	rec := e.syncCall(tablet, req(nil, nil))
	want := fmt.Sprintf(`"smart_list":[{"id":%q,"name":"Commute","colour":"sky","definition":{"podcasts":[%q],"states":["unplayed","in_progress"],`+
		`"downloaded_only":false,"include_archived":false,"min_minutes":5,"max_minutes":null,"published_within_days":null,"include_words":["Café"],`+
		`"exclude_words":[],"sort":"newest","limit":10,"auto_download":true,"keep":2,"notify_new":false},"removed":false,"updated_at":%d,"device_id":"phone"}],"bookmark":[],"folder":[],"podcast_folder":[],"generated_transcript":[],"episode_sort":[],"radio_favourite":[]}`, slID, feed, nowMS)
	if !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %s\nwant it to contain %s", rec.Body, want)
	}
	// A newer tombstone wins; an older edit loses.
	r := e.syncOK(tablet, req("1", changes("smart_list", smartList(slID, "Commute", def, true, nowMS+1, "tablet"))))
	if r.Cursor != "2" || len(r.Changes.SmartList) != 1 || r.Changes.SmartList[0]["removed"] != true {
		t.Fatalf("tombstone: %+v", r)
	}
	r = e.syncOK(phone, req("2", changes("smart_list", smartList(slID, "Old", def, false, nowMS, "phone"))))
	if r.Cursor != "2" || len(r.Changes.SmartList) != 0 {
		t.Fatalf("older edit applied: %+v", r)
	}
}

// Postgres jsonb adds whitespace after separators, so a definition just under
// 64 KiB compact is larger when stored: it still comes back canonical (the
// size rule applies to requests only).
func TestSmartListNearSizeLimitComesBackCanonicalOnPostgres(t *testing.T) {
	const open = `{"podcasts":[`
	const close = `],"states":["played"],"downloaded_only":false,"include_archived":false,"min_minutes":null,"max_minutes":null,` +
		`"published_within_days":null,"include_words":[],"exclude_words":[],"sort":"newest","limit":null,"auto_download":false,"keep":null,"notify_new":false}`
	var urls []string
	size := len(open) + len(close)
	for i := 0; i < 500; i++ {
		u := fmt.Sprintf("https://feeds.example.com/%04d/", i) + strings.Repeat("a", 100)
		if size+len(u)+3+1 > 65536 {
			break
		}
		urls = append(urls, `"`+u+`"`)
		size += len(u) + 3
	}
	def := open + strings.Join(urls, ",") + close
	if len(def) > 65536 || len(def) < 65536-400 || len(urls) < 400 {
		t.Fatalf("definition = %d bytes with %d urls", len(def), len(urls))
	}
	e := pgEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	body := fmt.Sprintf(`{"changes":{"smart_list":[{"id":%q,"name":"n","colour":"sky","definition":%s,"removed":false,"updated_at":1,"device_id":"d"}]}}`, slID, def)
	if rec := e.syncCall(tok, body); rec.Code != 200 {
		t.Fatalf("push = %d %s", rec.Code, rec.Body)
	}
	rec := e.syncCall(tok, req(nil, nil))
	if rec.Code != 200 {
		t.Fatalf("pull = %d %s", rec.Code, rec.Body)
	}
	if !strings.Contains(rec.Body.String(), `"definition":`+def+`,"removed"`) {
		t.Errorf("definition not returned canonical (body %d bytes)", rec.Body.Len())
	}
}

// Transcript blobs and their metadata through the handler on Postgres: upload, sync, download, tombstone.
func TestTranscriptsOnPostgres(t *testing.T) {
	s, err := store.Open(context.Background(), pgtest.SchemaURL(t))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Close)
	e := newEnv(t, httpapi.WithStore(s), httpapi.WithTranscripts(s))
	tok := e.signIn("a@example.com", "mac").AccessToken
	other := e.signIn("b@example.com", "mac").AccessToken
	raw := vtt("pg")
	if rec := e.upload(tok, tid, raw); rec.Code != 201 {
		t.Fatalf("PUT = %d %s", rec.Code, rec.Body)
	}
	if rec := e.upload(tok, tid, vtt("pg2")); rec.Code != 201 { // another version beside it
		t.Fatalf("second version PUT = %d", rec.Code)
	}
	if rec := e.upload(tok, tid, raw); rec.Code != 204 {
		t.Fatalf("PUT = %d", rec.Code)
	}
	e.wantError(e.getTranscript(tok, tid), 404, "not_found") // no live metadata yet
	e.syncOK(tok, req(nil, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(raw)), sha(raw), false, nowMS, "mac"))))
	if rec := e.getTranscript(tok, tid); rec.Code != 200 || !bytes.Equal(rec.Body.Bytes(), gz(t, raw)) || rec.Header().Get("X-Sha256") != sha(raw) {
		t.Fatalf("GET = %d %v", rec.Code, rec.Header())
	}
	e.wantError(e.getTranscript(other, tid), 404, "not_found")
	if rec := e.getTranscript(tok, tid); rec.Code != 200 {
		t.Fatalf("a live item keeps its blob: GET = %d", rec.Code)
	}
	e.syncOK(tok, req("1", changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(raw)), sha(raw), true, nowMS+1, "mac"))))
	e.wantError(e.getTranscript(tok, tid), 404, "not_found")
}
