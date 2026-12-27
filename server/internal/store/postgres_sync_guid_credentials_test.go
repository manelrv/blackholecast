// S8 of odd/tasks/build-22.md: rows with credentials in the guid never reach a
// pull, and a page boundary falling on them neither repeats nor loses items.
package store

import (
	"context"
	"reflect"
	"testing"
	"time"
)

func TestSyncPullSkipsGUIDsWithCredentialsAcrossPages(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "pages@example.com")
	ctx := context.Background()
	const x = "HTTPS://probe:synthetic@cdn.example/x"
	const f = "https://feeds.example/public.xml"
	const unicode = "httpſ://probe:synthetic@cdn.example/u"
	const near = "https://cdn.example/a@b"
	st := SyncStamp{UpdatedAt: 1, DeviceID: "writer"}
	base := SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: 1}
	seed := base
	seed.Changes.Queue = &SyncQueue{SyncStamp: st, Items: []SyncQueueEntry{{FeedURL: f, GUID: x}, {FeedURL: f, GUID: near}}}
	if _, err := p.Sync(ctx, seed); err != nil {
		t.Fatal(err)
	}
	seed.Changes = SyncChanges{}
	for _, g := range []string{x, unicode, x + "-2", x + "-3", near, x + "-tail"} {
		seed.Changes.EpisodeStates = append(seed.Changes.EpisodeStates, SyncEpisodeState{FeedURL: f, GUID: g, SyncStamp: st})
	}
	if _, err := p.Sync(ctx, seed); err != nil {
		t.Fatal(err)
	}
	type page struct {
		Items  []string
		Cursor int64
		More   bool
	}
	var got []page
	for range 4 {
		r, err := p.Sync(ctx, base)
		if err != nil {
			t.Fatal(err)
		}
		pg := page{Cursor: r.Cursor, More: r.More}
		for _, ch := range r.Changes {
			if ch.Queue != nil {
				for _, item := range ch.Queue.Items {
					pg.Items = append(pg.Items, item.GUID)
				}
			}
			if ch.EpisodeState != nil {
				pg.Items = append(pg.Items, ch.EpisodeState.GUID)
			}
		}
		got = append(got, pg)
		base.Cursor = r.Cursor
	}
	want := []page{{[]string{near}, 1, true}, {[]string{unicode}, 3, true}, {[]string{near}, 6, false}, {nil, 6, false}}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("pages got %#v want %#v", got, want)
	}
	if n := countRows(t, p, "sync_episode_states", u); n != 6 {
		t.Errorf("pull mutated states: %d rows", n)
	}
}
