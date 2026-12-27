package httpapi_test

import (
	"net/http"
	"strings"
	"testing"
)

// S8 of odd/tasks/build-22.md: an episode whose GUID embeds credentials (a feed
// without GUIDs uses the audio URL) is never stored. A sync write skips it
// silently with 200, so a build that still sends it is never stuck; the rest
// of the request is applied. Share creation refuses it.

const (
	secretGUID = "https://user:s3cret@cdn.example.com/private.mp3"
	tokenGUID  = "http://t0k3n@cdn.example.com/other.mp3"
	cleanGUID  = "https://cdn.example.com/clean.mp3"
)

func guids(items []map[string]any) []string {
	var out []string
	for _, i := range items {
		out = append(out, i["guid"].(string))
	}
	return out
}

func TestSyncSkipsGUIDsWithCredentialsOnEveryKind(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	raw := vtt("hola")
	body := req(nil, map[string]any{
		"subscriptions":  []syncItem{sub(feed, "Show", nowMS, "d")},
		"episode_states": []syncItem{ep(feed, secretGUID, 1, nowMS, "d"), ep(feed, tokenGUID, 1, nowMS, "d"), ep(feed, cleanGUID, 1, nowMS, "d")},
		"history":        []syncItem{hist(feed, secretGUID, 5, nowMS, "d"), hist(feed, cleanGUID, 5, nowMS, "d")},
		"episode_archive": []syncItem{
			archive(feed, tokenGUID, true, nowMS, "d"), archive(feed, cleanGUID, true, nowMS, "d")},
		"bookmark": []syncItem{
			bookmark("11111111-1111-4111-8111-111111111111", feed, secretGUID, 1000, "", nowMS-1, false, nowMS, "d"),
			bookmark("22222222-2222-4222-8222-222222222222", feed, cleanGUID, 1000, "", nowMS-1, false, nowMS, "d")},
		"generated_transcript": []syncItem{
			transcriptMeta(transcriptID(feed, secretGUID), feed, secretGUID, int64(len(raw)), sha(raw), false, nowMS, "d"),
			transcriptMeta(transcriptID(feed, cleanGUID), feed, cleanGUID, int64(len(raw)), sha(raw), false, nowMS, "d")},
	})

	rec := e.syncCall(tok, body)
	if rec.Code != http.StatusOK {
		t.Fatalf("sync = %d %s, want 200", rec.Code, rec.Body)
	}
	for _, part := range []string{"s3cret", "t0k3n", "user:"} {
		if strings.Contains(rec.Body.String(), part) {
			t.Errorf("the answer echoes %q: %s", part, rec.Body)
		}
	}
	// What a device that joins later is given: the stored items.
	other := e.signIn("a@example.com", "tablet").AccessToken
	stored := e.syncOK(other, req(nil, nil))
	c := stored.Changes
	for kind, got := range map[string][]string{
		"episode_states":       guids(c.EpisodeStates),
		"history":              guids(c.History),
		"episode_archive":      guids(c.EpisodeArchive),
		"bookmark":             guids(c.Bookmark),
		"generated_transcript": guids(c.GeneratedTranscript),
	} {
		if len(got) != 1 || got[0] != cleanGUID {
			t.Errorf("%s stored %v, want only the clean one", kind, got)
		}
	}
	if len(c.Subscriptions) != 1 {
		t.Errorf("the rest of the push was not applied: %d subscriptions", len(c.Subscriptions))
	}
}

func TestSyncDropsQueueEntriesWithCredentialsAndKeepsTheOthersInOrder(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	items := []syncItem{{"feed_url": feed, "guid": "A"}, {"feed_url": feed, "guid": secretGUID}, {"feed_url": feed, "guid": "B"}}
	rec := e.syncCall(tok, req(nil, map[string]any{"queue": syncItem{"items": items, "updated_at": nowMS, "device_id": "d"}}))
	if rec.Code != http.StatusOK || strings.Contains(rec.Body.String(), "s3cret") {
		t.Fatalf("sync = %d %s", rec.Code, rec.Body)
	}
	other := e.signIn("a@example.com", "tablet").AccessToken
	q := e.syncOK(other, req(nil, nil)).Changes.Queue
	got, _ := q["items"].([]any)
	if len(got) != 2 || got[0].(map[string]any)["guid"] != "A" || got[1].(map[string]any)["guid"] != "B" {
		t.Errorf("stored queue = %v, want [A B]", q)
	}
}

func TestSyncStillRefusesAMalformedItemNextToACredentialGUID(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	bad := ep(feed, secretGUID, -1, nowMS, "d") // negative position: still invalid
	if rec := e.syncCall(tok, req(nil, changes("episode_states", bad))); rec.Code != http.StatusBadRequest {
		t.Errorf("sync = %d %s, want 400: skipping is only for valid items", rec.Code, rec.Body)
	}
}

func TestShareCreateRefusesAnEpisodeWhoseGUIDHasCredentials(t *testing.T) {
	for _, guid := range []string{secretGUID, tokenGUID} {
		s := newShares()
		rec := postShare(shareAPI(s), episodeBody(func(m map[string]any) { m["episodeGuid"] = guid }), "")
		if rec.Code != http.StatusBadRequest || errorCode(t, rec) != "private_feed" {
			t.Errorf("%s: %d %s", guid, rec.Code, rec.Body)
		}
		if n := s.upserts.Load(); n != 0 {
			t.Errorf("%s: a refused request reached the store %d times", guid, n)
		}
		if strings.Contains(rec.Body.String(), "s3cret") || strings.Contains(rec.Body.String(), "t0k3n") {
			t.Errorf("%s: the error repeats the input: %s", guid, rec.Body)
		}
	}
	// An at-sign elsewhere in the GUID is not userinfo.
	for _, guid := range []string{cleanGUID, "https://cdn.example.com/a@b.mp3", "user@example.com"} {
		if rec := postShare(shareAPI(newShares()), episodeBody(func(m map[string]any) { m["episodeGuid"] = guid }), ""); rec.Code != http.StatusCreated {
			t.Errorf("%s: %d %s", guid, rec.Code, rec.Body)
		}
	}
}
