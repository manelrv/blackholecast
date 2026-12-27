package httpapi_test

import (
	"context"
	"net/http"
	"reflect"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/store"
)

// S8 of odd/tasks/build-22.md, rows an older build stored (before the skip
// rule): never returned in any sync response, and a request that carries
// credentials in a guid is still accepted and echoes nothing.

const legacyGUID = "https://synthetic-user:synthetic-password@media.example/e"

// A queue from a build that still sends the entry: stored without it, the
// stamp clamped as for any queue.
func TestSyncQueueWithCredentialsIsStoredWithoutThemAndClamped(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("old@example.com", "old").AccessToken
	future := nowMS + int64(time.Hour/time.Millisecond)
	q := syncItem{"items": []syncItem{{"feed_url": feed, "guid": "A"}, {"feed_url": feed, "guid": legacyGUID}, {"feed_url": feed, "guid": "B"}}, "updated_at": future, "device_id": "old"}
	got := e.syncOK(tok, req(nil, map[string]any{"queue": q})).Changes.Queue
	var ids []string
	for _, row := range got["items"].([]any) {
		ids = append(ids, row.(map[string]any)["guid"].(string))
	}
	if int64(got["updated_at"].(float64)) >= future {
		t.Errorf("queue stamp not clamped: %v", got["updated_at"])
	}
	if !reflect.DeepEqual(ids, []string{"A", "B"}) {
		t.Errorf("returned guids = %v, want [A B]", ids)
	}
}

// Rows stored by an older build are not echoed in the answer to a later
// request of the same device, nor given to another device.
func TestSyncNeverReturnsLegacyRowsWithCredentials(t *testing.T) {
	e := newEnv(t)
	auth := e.signIn("legacy@example.com", "writer")
	stamp := store.SyncStamp{UpdatedAt: nowMS, DeviceID: "writer"}
	_, err := e.st.Sync(context.Background(), store.SyncParams{UserID: auth.User.ID, Now: t0, Changes: store.SyncChanges{
		EpisodeStates:  []store.SyncEpisodeState{{FeedURL: feed, GUID: legacyGUID, PositionMS: 1, SyncStamp: stamp}, {FeedURL: feed, GUID: "clean", PositionMS: 1, SyncStamp: stamp}},
		EpisodeArchive: []store.SyncEpisodeArchive{{FeedURL: feed, GUID: legacyGUID, Archived: true, SyncStamp: stamp}},
		Queue:          &store.SyncQueue{Items: []store.SyncQueueEntry{{FeedURL: feed, GUID: legacyGUID}, {FeedURL: feed, GUID: "clean"}}, SyncStamp: stamp},
	}})
	if err != nil {
		t.Fatal(err)
	}
	resend := e.syncCall(auth.AccessToken, req(nil, changes("episode_states", ep(feed, legacyGUID, 2, nowMS+1, "writer"))))
	if resend.Code != http.StatusOK || strings.Contains(resend.Body.String(), "synthetic-password") {
		t.Errorf("resend: %d %s", resend.Code, resend.Body)
	}
	other := e.signIn("legacy@example.com", "tablet").AccessToken
	pull := e.syncCall(other, req(nil, nil))
	if pull.Code != http.StatusOK || strings.Contains(pull.Body.String(), "synthetic-password") {
		t.Errorf("pull: %d %s", pull.Code, pull.Body)
	}
	r := e.syncOK(other, req(nil, nil))
	if len(r.Changes.EpisodeStates) != 1 || r.Changes.EpisodeStates[0]["guid"] != "clean" {
		t.Errorf("episode states = %v, want only the clean one", r.Changes.EpisodeStates)
	}
	if items, _ := r.Changes.Queue["items"].([]any); len(items) != 1 {
		t.Errorf("queue = %v, want only the clean entry", r.Changes.Queue)
	}
}

// A request with a malformed item next to a credentialed one is refused whole
// and changes nothing.
func TestSyncMalformedQueueNextToCredentialsIsAtomic(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("atomic@example.com", "d").AccessToken
	before := e.syncOK(tok, req(nil, nil))
	q := syncItem{"items": []syncItem{{"feed_url": feed, "guid": legacyGUID}, {"feed_url": feed}}, "updated_at": nowMS, "device_id": "d"}
	r := e.syncCall(tok, req(nil, map[string]any{"queue": q, "subscriptions": []syncItem{sub(feed, "Show", nowMS, "d")}}))
	if r.Code != http.StatusBadRequest || errorCode(t, r) != "invalid_request" || !strings.Contains(r.Body.String(), "changes.queue.items[1] needs an http or https feed_url and a guid within the limits") {
		t.Fatalf("malformed response: %d %s", r.Code, r.Body)
	}
	after := e.syncOK(tok, req(nil, nil))
	if !reflect.DeepEqual(before, after) {
		t.Fatalf("rejected request changed store/cursor: before=%+v after=%+v", before, after)
	}
}
