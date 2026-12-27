package storetest

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"reflect"
	"sort"
	"strconv"
	"strings"
	gosync "sync"
	"testing"
	"time"

	"blackholecast/server/internal/store"
)

const noUser = "00000000-0000-0000-0000-000000000001" // well-formed, never created

func stamp(ms int64, dev string) store.SyncStamp {
	return store.SyncStamp{UpdatedAt: ms, DeviceID: dev}
}

// syncKinds drive the same last-writer-wins checks through every item kind.
// put builds a request holding one item with payload n and the given stamp;
// get reads n back from a change (ok false when the change is another kind).
var syncKinds = []struct {
	name string
	put  func(n int64, st store.SyncStamp) store.SyncChanges
	get  func(c store.SyncChange) (int64, bool)
}{
	{"subscription",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{Subscriptions: []store.SyncSubscription{{FeedURL: "https://f.example/rss", Title: strconv.FormatInt(n, 10), AddedAt: 1, SyncStamp: st}}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.Subscription == nil {
				return 0, false
			}
			n, _ := strconv.ParseInt(c.Subscription.Title, 10, 64)
			return n, true
		}},
	{"episode state",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{EpisodeStates: []store.SyncEpisodeState{{FeedURL: "https://f.example/rss", GUID: "g1", PositionMS: n, SyncStamp: st}}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.EpisodeState == nil {
				return 0, false
			}
			return c.EpisodeState.PositionMS, true
		}},
	{"queue",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{Queue: &store.SyncQueue{Items: []store.SyncQueueEntry{{FeedURL: "https://f.example/rss", GUID: strconv.FormatInt(n, 10)}}, SyncStamp: st}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.Queue == nil || len(c.Queue.Items) != 1 {
				return 0, false
			}
			n, _ := strconv.ParseInt(c.Queue.Items[0].GUID, 10, 64)
			return n, true
		}},
	{"setting",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{Settings: []store.SyncSetting{{Key: "skip_back_seconds", Value: []byte(strconv.FormatInt(n, 10)), SyncStamp: st}}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.Setting == nil {
				return 0, false
			}
			n, _ := strconv.ParseInt(string(c.Setting.Value), 10, 64)
			return n, true
		}},
	{"podcast settings",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{{FeedURL: "https://f.example/rss", SkipIntroSeconds: int(n) * 5, SyncStamp: st}}} // seconds are multiples of 5
		},
		func(c store.SyncChange) (int64, bool) {
			if c.PodcastSettings == nil {
				return 0, false
			}
			return int64(c.PodcastSettings.SkipIntroSeconds / 5), true
		}},
	{"history",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{History: []store.SyncHistory{histEntry("https://f.example/rss", "g1", n, st)}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.History == nil {
				return 0, false
			}
			return c.History.ListenedAt, true
		}},
	{"smart list",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{SmartList: []store.SyncSmartList{smartListEntry(smartListID, strconv.FormatInt(n, 10), st)}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.SmartList == nil {
				return 0, false
			}
			n, _ := strconv.ParseInt(c.SmartList.Name, 10, 64)
			return n, true
		}},
	{"bookmark",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{Bookmark: []store.SyncBookmark{bookmarkEntry(bookmarkID, n, "note", st)}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.Bookmark == nil {
				return 0, false
			}
			return c.Bookmark.PositionMS, true
		}},
	{"folder",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{Folder: []store.SyncFolder{folderEntry(folderID, n, st)}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.Folder == nil {
				return 0, false
			}
			return c.Folder.Position, true
		}},
	{"podcast folder",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			id := fmt.Sprintf("00000000-0000-4000-8000-%012d", n)
			return store.SyncChanges{PodcastFolder: []store.SyncPodcastFolder{{FeedURL: "https://f.example/rss", FolderID: &id, SyncStamp: st}}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.PodcastFolder == nil || c.PodcastFolder.FolderID == nil {
				return 0, false
			}
			n, _ := strconv.ParseInt((*c.PodcastFolder.FolderID)[24:], 10, 64)
			return n, true
		}},
	{"generated transcript",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{transcriptEntry(blobIDA, n, st)}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.GeneratedTranscript == nil {
				return 0, false
			}
			return c.GeneratedTranscript.Size, true
		}},
	{"radio favourite",
		func(n int64, st store.SyncStamp) store.SyncChanges {
			return store.SyncChanges{RadioFavourite: []store.SyncRadioFavourite{radioEntry("curated:rac1", n, st)}}
		},
		func(c store.SyncChange) (int64, bool) {
			if c.RadioFavourite == nil {
				return 0, false
			}
			return c.RadioFavourite.Position, true
		}},
}

// radioEntry is a favourite station at the given position.
func radioEntry(id string, pos int64, st store.SyncStamp) store.SyncRadioFavourite {
	cc, icon := "ES", "https://radio.example/logo.png"
	return store.SyncRadioFavourite{StationID: id, Name: "RAC1", StreamURL: "https://radio.example/live.mp3", Favicon: &icon,
		CountryCode: &cc, Languages: []string{"ca", "catalan"}, HLS: false, Position: pos, SyncStamp: st}
}

// transcriptEntry is generated-transcript metadata whose size is n and whose
// hash is made from n, so two entries of different n describe different blobs.
func transcriptEntry(id string, n int64, st store.SyncStamp) store.SyncGeneratedTranscript {
	return store.SyncGeneratedTranscript{ID: id, FeedURL: "https://f.example/rss", GUID: "g1", Language: "en", Model: "base.en",
		Size: n, SHA256: fmt.Sprintf("%064x", n), CreatedAt: 1000 + n, SyncStamp: st}
}

const folderID = "8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64"

// folderEntry is a folder at the given position.
func folderEntry(id string, pos int64, st store.SyncStamp) store.SyncFolder {
	return store.SyncFolder{ID: id, Name: "News", Colour: "sky", Icon: "news", Position: pos, SyncStamp: st}
}

const bookmarkID = "5d1c0a7e-9b3f-4e21-8c64-7a2f1d9e0b35"

// bookmarkEntry is a bookmark at the given position with the given note.
func bookmarkEntry(id string, pos int64, note string, st store.SyncStamp) store.SyncBookmark {
	return store.SyncBookmark{ID: id, FeedURL: "https://f.example/rss", GUID: "g1", PositionMS: pos, Note: note, CreatedAt: 1000 + pos, SyncStamp: st}
}

const smartListID = "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10"

const smartListDefinition = `{"podcasts":["https://f.example/rss"],"states":["unplayed"],"downloaded_only":true,"include_archived":false,"min_minutes":5,"max_minutes":null,` +
	`"published_within_days":30,"include_words":["Café"],"exclude_words":[],"sort":"newest","limit":25,"auto_download":true,"keep":3,"notify_new":false}`

// smartListEntry is a smart list whose name is the given text.
func smartListEntry(id, name string, st store.SyncStamp) store.SyncSmartList {
	return store.SyncSmartList{ID: id, Name: name, Colour: "sky", Definition: []byte(smartListDefinition), SyncStamp: st}
}

// sameJSON reports whether a and b are the same JSON value (the store may
// normalise key order and spacing of a stored definition).
func sameJSON(a, b []byte) bool {
	var x, y any
	return json.Unmarshal(a, &x) == nil && json.Unmarshal(b, &y) == nil && reflect.DeepEqual(x, y)
}

// statEntry is a listening-stat item whose listened_ms is n; the device id of
// the key is the one of the stamp.
func statEntry(feed, day string, n int64, st store.SyncStamp) store.SyncListeningStat {
	return store.SyncListeningStat{Day: day, FeedURL: feed, ListenedMS: n, SpeedSavedMS: n + 1, SkipSavedMS: n + 2, SyncStamp: st}
}

// histEntry is a history item whose listened_at is n.
func histEntry(feed, guid string, n int64, st store.SyncStamp) store.SyncHistory {
	pub := int64(7)
	return store.SyncHistory{FeedURL: feed, GUID: guid, ListenedAt: n, EpisodeTitle: "Episode", PodcastTitle: "Show",
		ImageURL: "https://i.example/a.jpg", EnclosureURL: "https://c.example/e.mp3", DurationMS: 3600000, PublishedAt: &pub, SyncStamp: st}
}

// changeID identifies an item across kinds, for assertions.
func changeID(c store.SyncChange) string {
	switch {
	case c.Subscription != nil:
		return "sub:" + c.Subscription.FeedURL
	case c.EpisodeState != nil:
		return "ep:" + c.EpisodeState.FeedURL + "|" + c.EpisodeState.GUID
	case c.Queue != nil:
		return "queue"
	case c.Setting != nil:
		return "setting:" + c.Setting.Key
	case c.PodcastSettings != nil:
		return "podcast:" + c.PodcastSettings.FeedURL
	case c.History != nil:
		return "history:" + c.History.FeedURL + "|" + c.History.GUID
	case c.SmartList != nil:
		return "smartlist:" + c.SmartList.ID
	case c.Bookmark != nil:
		return "bookmark:" + c.Bookmark.ID
	case c.GeneratedTranscript != nil:
		return "transcript:" + c.GeneratedTranscript.ID
	case c.Folder != nil:
		return "folder:" + c.Folder.ID
	case c.PodcastFolder != nil:
		return "podcastfolder:" + c.PodcastFolder.FeedURL
	case c.RadioFavourite != nil:
		return "radio:" + c.RadioFavourite.StationID
	case c.EpisodeArchive != nil:
		return "archive:" + c.EpisodeArchive.FeedURL + "|" + c.EpisodeArchive.GUID
	case c.ListeningStat != nil:
		return "stat:" + c.ListeningStat.Day + "|" + c.ListeningStat.FeedURL + "|" + c.ListeningStat.DeviceID
	}
	return "?"
}

func runSync(t *testing.T, newStore func(t *testing.T) store.Store) {
	ctx := context.Background()
	sub := func(name string, fn func(t *testing.T, s store.Store)) {
		t.Run("sync/"+name, func(t *testing.T) { fn(t, newStore(t)) })
	}
	user := func(t *testing.T, s store.Store, email string) store.User {
		t.Helper()
		if _, err := reserveActive(ctx, s, newCode(email, "111111", t0), lim); err != nil {
			t.Fatal(err)
		}
		u, err := s.SignIn(ctx, store.SignInParams{Email: email, Check: matches("111111"), MaxAttempts: 5, DeviceName: "d", Tokens: tokens(email, t0), Now: t0})
		if err != nil {
			t.Fatal(err)
		}
		return u
	}
	sync := func(t *testing.T, s store.Store, u store.User, cursor int64, ch store.SyncChanges, limit int) store.SyncResult {
		t.Helper()
		r, err := s.Sync(ctx, store.SyncParams{UserID: u.ID, Cursor: cursor, Changes: ch, Now: t0, Limit: limit})
		if err != nil {
			t.Fatalf("Sync: %v", err)
		}
		return r
	}
	pull := func(t *testing.T, s store.Store, u store.User) []store.SyncChange {
		t.Helper()
		return sync(t, s, u, 0, store.SyncChanges{}, 1000).Changes
	}
	base := t0.UnixMilli()

	sub("an empty account has nothing, cursor 0", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		r := sync(t, s, u, 0, store.SyncChanges{}, 500)
		if r.Cursor != 0 || r.More || len(r.Changes) != 0 {
			t.Errorf("result = %+v", r)
		}
	})

	// S8 of build 22: a row an older build stored with credentials in its guid
	// is never returned, in any kind, and never makes a page empty by itself.
	const credFeed = "https://a.example/rss"
	const secret = "https://user:s3cret@cdn.example/a.mp3"
	state := func(guid string, ms int64) store.SyncEpisodeState {
		return store.SyncEpisodeState{FeedURL: credFeed, GUID: guid, PositionMS: 1, SyncStamp: stamp(ms, "d1")}
	}
	stateGUIDs := func(r store.SyncResult) (out []string) {
		for _, c := range r.Changes {
			if c.EpisodeState != nil {
				out = append(out, c.EpisodeState.GUID)
			}
		}
		return out
	}

	sub("rows with credentials in the guid are skipped before the page is cut", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		sync(t, s, u, 0, store.SyncChanges{EpisodeStates: []store.SyncEpisodeState{
			state("g1", base), state(secret, base), state(secret+"2", base), state("g2", base), state("g3", base)}}, 500)
		// Seqs: g1 1, secret 2, secret2 3, g2 4, g3 5. A page of two is two clean items.
		first := sync(t, s, u, 0, store.SyncChanges{}, 2)
		if got := stateGUIDs(first); !reflect.DeepEqual(got, []string{"g1", "g2"}) || !first.More || first.Cursor != 4 {
			t.Fatalf("first page = %v more %v cursor %d", got, first.More, first.Cursor)
		}
		second := sync(t, s, u, first.Cursor, store.SyncChanges{}, 2)
		if got := stateGUIDs(second); !reflect.DeepEqual(got, []string{"g3"}) || second.More || second.Cursor != 5 {
			t.Fatalf("second page = %v more %v cursor %d", got, second.More, second.Cursor)
		}
		// Only filtered rows after the last clean one: nothing more to pull.
		sync(t, s, u, 0, store.SyncChanges{EpisodeStates: []store.SyncEpisodeState{state(secret+"3", base), state(secret+"4", base)}}, 500)
		tail := sync(t, s, u, 5, store.SyncChanges{}, 1)
		if len(tail.Changes) != 0 || tail.More {
			t.Fatalf("tail = %+v, want an empty last page", tail)
		}
		// The echo of this device's own write is filtered too.
		echo := sync(t, s, u, 0, store.SyncChanges{EpisodeStates: []store.SyncEpisodeState{state(secret+"5", base+1)}}, 500)
		for _, g := range stateGUIDs(echo) {
			if g != "g1" && g != "g2" && g != "g3" {
				t.Errorf("echoed %q", g)
			}
		}
	})

	sub("no kind returns a guid with credentials; a queue loses only those entries", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		st := stamp(base, "d1")
		sync(t, s, u, 0, store.SyncChanges{
			EpisodeStates:       []store.SyncEpisodeState{state(secret, base)},
			History:             []store.SyncHistory{histEntry(credFeed, secret, 5, st)},
			EpisodeArchive:      []store.SyncEpisodeArchive{{FeedURL: credFeed, GUID: secret, Archived: true, SyncStamp: st}},
			Bookmark:            []store.SyncBookmark{{ID: bookmarkID, FeedURL: credFeed, GUID: secret, PositionMS: 1, SyncStamp: st}},
			GeneratedTranscript: []store.SyncGeneratedTranscript{{ID: fmt.Sprintf("%064x", 7), FeedURL: credFeed, GUID: secret, Language: "en", Model: "base.en", Size: 1, SHA256: fmt.Sprintf("%064x", 1), CreatedAt: 1, SyncStamp: st}},
			Queue:               &store.SyncQueue{Items: []store.SyncQueueEntry{{FeedURL: credFeed, GUID: "A"}, {FeedURL: credFeed, GUID: secret}, {FeedURL: credFeed, GUID: "B"}}, SyncStamp: st},
		}, 500)
		for _, c := range pull(t, s, u) {
			switch {
			case c.Queue != nil:
				if !reflect.DeepEqual(c.Queue.Items, []store.SyncQueueEntry{{FeedURL: credFeed, GUID: "A"}, {FeedURL: credFeed, GUID: "B"}}) {
					t.Errorf("queue = %+v, want [A B]", c.Queue.Items)
				}
			default:
				t.Errorf("returned %s", changeID(c))
			}
		}
	})

	sub("episode archive is its own item, keyed by feed and guid, and never touches the episode state", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		const feed = "https://a.example/rss"
		sync(t, s, u, 0, store.SyncChanges{EpisodeStates: []store.SyncEpisodeState{{FeedURL: feed, GUID: "yes", PositionMS: 5, SyncStamp: stamp(base, "d1")}}}, 500)
		r := sync(t, s, u, 1, store.SyncChanges{EpisodeArchive: []store.SyncEpisodeArchive{
			{FeedURL: feed, GUID: "yes", Archived: true, SyncStamp: stamp(base+5, "d2")},
			{FeedURL: feed, GUID: "no", SyncStamp: stamp(base, "d1")},
			{FeedURL: "https://b.example/rss", GUID: "yes", Archived: true, SyncStamp: stamp(base, "d1")},
		}}, 500)
		if len(r.Changes) != 3 || r.Cursor != 4 {
			t.Fatalf("cursor %d, %d changes", r.Cursor, len(r.Changes))
		}
		want := []store.SyncEpisodeArchive{
			{FeedURL: feed, GUID: "yes", Archived: true, SyncStamp: stamp(base+5, "d2")},
			{FeedURL: feed, GUID: "no", SyncStamp: stamp(base, "d1")},
			{FeedURL: "https://b.example/rss", GUID: "yes", Archived: true, SyncStamp: stamp(base, "d1")},
		}
		for i, w := range want {
			if got := r.Changes[i].EpisodeArchive; got == nil || *got != w || r.Changes[i].Seq != int64(i+2) {
				t.Errorf("item %d = %+v seq %d, want %+v seq %d", i, got, r.Changes[i].Seq, w, i+2)
			}
		}
		if changeID(r.Changes[0]) != "archive:"+feed+"|yes" {
			t.Errorf("changeID = %s", changeID(r.Changes[0]))
		}
		// The episode state is untouched: same seq, position and stamp.
		all := pull(t, s, u)
		if len(all) != 4 || all[0].EpisodeState == nil || all[0].Seq != 1 || all[0].EpisodeState.PositionMS != 5 || all[0].EpisodeState.DeviceID != "d1" {
			t.Errorf("episode state changed: %+v", all[0])
		}
	})

	sub("last writer wins for an episode archive, whole item", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		const feed = "https://a.example/rss"
		put := func(archived bool, st store.SyncStamp) {
			sync(t, s, u, 0, store.SyncChanges{EpisodeArchive: []store.SyncEpisodeArchive{{FeedURL: feed, GUID: "g", Archived: archived, SyncStamp: st}}}, 500)
		}
		stored := func() (bool, int64, string) {
			ch := pull(t, s, u)
			if len(ch) != 1 || ch[0].EpisodeArchive == nil {
				t.Fatalf("changes = %+v", ch)
			}
			return ch[0].EpisodeArchive.Archived, ch[0].Seq, ch[0].EpisodeArchive.DeviceID
		}
		put(true, stamp(base, "b"))
		if a, seq, _ := stored(); !a || seq != 1 {
			t.Fatalf("first write: %v seq %d", a, seq)
		}
		put(false, stamp(base-1, "z")) // older loses, takes no seq
		put(false, stamp(base, "b"))   // equal changes nothing
		put(false, stamp(base, "A"))   // same time, smaller device id loses
		if a, seq, _ := stored(); !a || seq != 1 {
			t.Fatalf("losers applied: %v seq %d", a, seq)
		}
		put(false, stamp(base, "c")) // same time, greater device id wins
		if a, seq, dev := stored(); a || seq != 2 || dev != "c" {
			t.Fatalf("greater device id: %v seq %d dev %s", a, seq, dev)
		}
		put(true, stamp(base+1, "a")) // newer wins
		if a, seq, _ := stored(); !a || seq != 3 {
			t.Fatalf("newer: %v seq %d", a, seq)
		}
	})

	sub("episode archive updated_at is clamped to the server clock plus two minutes", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		r := sync(t, s, u, 0, store.SyncChanges{EpisodeArchive: []store.SyncEpisodeArchive{{FeedURL: "https://a.example/rss", GUID: "g", Archived: true, SyncStamp: stamp(base+time.Hour.Milliseconds(), "d")}}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].EpisodeArchive.UpdatedAt != t0.UnixMilli() {
			t.Fatalf("changes = %+v, want updated_at %d", r.Changes, t0.UnixMilli())
		}
	})

	sub("stores every kind, numbers them in request order and returns them", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		played := base - 5
		speed := 12
		r := sync(t, s, u, 0, store.SyncChanges{
			Subscriptions: []store.SyncSubscription{
				{FeedURL: "https://a.example/rss", Title: "A", AddedAt: 10, SyncStamp: stamp(base, "d1")},
				{FeedURL: "https://b.example/rss", Title: "B", AddedAt: 11, Removed: true, SyncStamp: stamp(base, "d1")},
			},
			EpisodeStates: []store.SyncEpisodeState{
				{FeedURL: "https://a.example/rss", GUID: "e1", PositionMS: 1234, Played: true, PlayedAt: &played, SyncStamp: stamp(base, "d1")},
				{FeedURL: "https://a.example/rss", GUID: "e2", PositionMS: 0, SyncStamp: stamp(base, "d1")},
			},
			Queue: &store.SyncQueue{Items: []store.SyncQueueEntry{{FeedURL: "https://a.example/rss", GUID: "e2"}, {FeedURL: "https://a.example/rss", GUID: "e1"}}, SyncStamp: stamp(base, "d1")},
			Settings: []store.SyncSetting{
				{Key: "playback_speed", Value: []byte("1.25"), SyncStamp: stamp(base, "d1")},
				{Key: "autoplay_queue", Value: []byte("true"), SyncStamp: stamp(base, "d1")},
			},
			PodcastSettings: []store.SyncPodcastSettings{
				{FeedURL: "https://a.example/rss", SpeedTenths: &speed, SkipIntroSeconds: 30, SkipOutroSeconds: 15, SyncStamp: stamp(base, "d1")},
				{FeedURL: "https://b.example/rss", SyncStamp: stamp(base, "d1")},
			},
		}, 500)
		if len(r.Changes) != 9 || r.Cursor != 9 || r.More {
			t.Fatalf("cursor %d more %v, %d changes", r.Cursor, r.More, len(r.Changes))
		}
		want := []string{"sub:https://a.example/rss", "sub:https://b.example/rss", "ep:https://a.example/rss|e1", "ep:https://a.example/rss|e2", "queue", "setting:playback_speed", "setting:autoplay_queue", "podcast:https://a.example/rss", "podcast:https://b.example/rss"}
		for i, c := range r.Changes {
			if c.Seq != int64(i+1) || changeID(c) != want[i] {
				t.Errorf("change %d = seq %d %s, want seq %d %s", i, c.Seq, changeID(c), i+1, want[i])
			}
		}
		b := r.Changes[1].Subscription
		if b.Title != "B" || b.AddedAt != 11 || !b.Removed || b.UpdatedAt != base || b.DeviceID != "d1" {
			t.Errorf("subscription = %+v", b)
		}
		e1, e2 := r.Changes[2].EpisodeState, r.Changes[3].EpisodeState
		if e1.PositionMS != 1234 || !e1.Played || e1.PlayedAt == nil || *e1.PlayedAt != played {
			t.Errorf("episode 1 = %+v", e1)
		}
		if e2.Played || e2.PlayedAt != nil {
			t.Errorf("episode 2 = %+v, want unplayed with no played_at", e2)
		}
		q := r.Changes[4].Queue
		if len(q.Items) != 2 || q.Items[0].GUID != "e2" || q.Items[1].GUID != "e1" {
			t.Errorf("queue order = %+v", q.Items)
		}
		if string(r.Changes[5].Setting.Value) != "1.25" || string(r.Changes[6].Setting.Value) != "true" {
			t.Errorf("settings = %s %s", r.Changes[5].Setting.Value, r.Changes[6].Setting.Value)
		}
		pa, pb := r.Changes[7].PodcastSettings, r.Changes[8].PodcastSettings
		if pa.SpeedTenths == nil || *pa.SpeedTenths != 12 || pa.SkipIntroSeconds != 30 || pa.SkipOutroSeconds != 15 || pa.UpdatedAt != base || pa.DeviceID != "d1" {
			t.Errorf("podcast settings a = %+v", pa)
		}
		if pb.SpeedTenths != nil || pb.SkipIntroSeconds != 0 || pb.SkipOutroSeconds != 0 {
			t.Errorf("podcast settings b = %+v, want no speed and zero skips", pb)
		}
		// An empty queue is a real value (everything was removed).
		r = sync(t, s, u, 9, store.SyncChanges{Queue: &store.SyncQueue{Items: nil, SyncStamp: stamp(base+1, "d1")}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].Queue == nil || len(r.Changes[0].Queue.Items) != 0 || r.Changes[0].Seq != 10 {
			t.Errorf("empty queue = %+v", r.Changes)
		}
	})

	for _, k := range syncKinds {
		sub("last writer wins for a "+k.name, func(t *testing.T, s store.Store) {
			u := user(t, s, "a@example.com")
			stored := func() (int64, int64) { // payload and seq of the item
				ch := pull(t, s, u)
				if len(ch) != 1 {
					t.Fatalf("%d changes, want 1", len(ch))
				}
				n, ok := k.get(ch[0])
				if !ok {
					t.Fatalf("wrong kind: %s", changeID(ch[0]))
				}
				return n, ch[0].Seq
			}
			steps := []struct {
				why   string
				n     int64
				st    store.SyncStamp
				wins  bool
				wantN int64
			}{
				{"first write", 1, stamp(base, "b"), true, 1},
				{"newer updated_at wins", 2, stamp(base+1, "a"), true, 2},
				{"older updated_at loses", 3, stamp(base, "z"), false, 2},
				{"equal stamp changes nothing", 4, stamp(base+1, "a"), false, 2},
				{"same time, smaller device id loses", 5, stamp(base+1, "A"), false, 2},
				{"same time, greater device id wins", 6, stamp(base+1, "b"), true, 6},
				{"device ids compare bytewise, not by locale", 7, stamp(base+1, "é"), true, 7},
				{"upper-case is below lower-case", 8, stamp(base+2, "a"), true, 8},
				{"…so upper-case loses at the same time", 9, stamp(base+2, "B"), false, 8},
			}
			last := int64(0)
			for _, st := range steps {
				r := sync(t, s, u, last, k.put(st.n, st.st), 500)
				n, seq := stored()
				if n != st.wantN {
					t.Fatalf("%s: stored payload %d, want %d", st.why, n, st.wantN)
				}
				if st.wins {
					if seq != last+1 || len(r.Changes) != 1 || r.Cursor != seq {
						t.Fatalf("%s: seq %d (cursor %d, %d changes), want one change with seq %d", st.why, seq, r.Cursor, len(r.Changes), last+1)
					}
					last = seq
				} else if seq != last || len(r.Changes) != 0 || r.Cursor != last {
					// A lost merge allocates no sequence number and changes nothing.
					t.Fatalf("%s: seq %d, cursor %d, %d changes; want seq %d, none", st.why, seq, r.Cursor, len(r.Changes), last)
				}
			}
		})
	}

	sub("a request that lost the merge still gets the winner, from cursor 0", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		sync(t, s, u, 0, syncKinds[0].put(2, stamp(base+10, "phone")), 500)
		r := sync(t, s, u, 0, syncKinds[0].put(1, stamp(base, "tablet")), 500)
		if len(r.Changes) != 1 || r.Changes[0].Subscription.Title != "2" || r.Changes[0].Subscription.DeviceID != "phone" {
			t.Errorf("changes = %+v", r.Changes)
		}
	})

	sub("the caller's own accepted items come back after its cursor", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		sync(t, s, u, 0, syncKinds[0].put(1, stamp(base, "d")), 500)
		r := sync(t, s, u, 1, syncKinds[1].put(2, stamp(base, "d")), 500)
		if len(r.Changes) != 1 || r.Changes[0].EpisodeState == nil || r.Changes[0].Seq != 2 {
			t.Errorf("changes = %+v", r.Changes)
		}
	})

	sub("updated_at is clamped to the server clock plus two minutes", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		limit := t0.Add(2 * time.Minute).UnixMilli()
		r := sync(t, s, u, 0, store.SyncChanges{Subscriptions: []store.SyncSubscription{
			{FeedURL: "https://at-limit.example/rss", Title: "x", SyncStamp: stamp(limit, "d")},
			{FeedURL: "https://past-limit.example/rss", Title: "x", SyncStamp: stamp(limit+1, "d")},
			{FeedURL: "https://far.example/rss", Title: "x", SyncStamp: stamp(base+24*3600*1000, "d")},
		}}, 500)
		got := map[string]int64{}
		for _, c := range r.Changes {
			got[c.Subscription.FeedURL] = c.Subscription.UpdatedAt
		}
		if got["https://at-limit.example/rss"] != limit {
			t.Errorf("at the limit: %d, want unchanged %d", got["https://at-limit.example/rss"], limit)
		}
		if got["https://past-limit.example/rss"] != base || got["https://far.example/rss"] != base {
			t.Errorf("past the limit: %v, want the server clock %d", got, base)
		}
		// The clamped value is what later writes are compared with: another
		// device a little ahead of the server clock (inside the skew) wins.
		r = sync(t, s, u, r.Cursor, store.SyncChanges{Subscriptions: []store.SyncSubscription{
			{FeedURL: "https://far.example/rss", Title: "later", SyncStamp: stamp(base+1000, "d")},
		}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].Subscription.Title != "later" {
			t.Errorf("after clamp: %+v", r.Changes)
		}
	})

	sub("pages follow the sequence across kinds", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		put := func(i int, kind int) {
			ch := store.SyncChanges{}
			switch kind {
			case 0:
				ch.Subscriptions = []store.SyncSubscription{{FeedURL: fmt.Sprintf("https://f%d.example/rss", i), Title: "t", SyncStamp: stamp(base, "d")}}
			case 1:
				ch.EpisodeStates = []store.SyncEpisodeState{{FeedURL: "https://f.example/rss", GUID: fmt.Sprintf("g%d", i), SyncStamp: stamp(base, "d")}}
			case 2:
				ch.Queue = &store.SyncQueue{Items: []store.SyncQueueEntry{{FeedURL: "https://f.example/rss", GUID: fmt.Sprint(i)}}, SyncStamp: stamp(base+int64(i), "d")}
			case 3:
				ch.Settings = []store.SyncSetting{{Key: "skip_back_seconds", Value: []byte(strconv.Itoa(i)), SyncStamp: stamp(base+int64(i), "d")}}
			}
			sync(t, s, u, 0, ch, 500)
		}
		// seq 1..8, kinds interleaved; the queue (seq 3) and the setting
		// (seq 4) are then overwritten by seq 9 and 10 and must show up last.
		for i, kind := range []int{0, 1, 2, 3, 1, 0, 3, 1} {
			put(i, kind)
		}
		put(100, 2) // seq 9 replaces the queue; the setting at seq 7 replaced seq 4 already
		put(101, 3)
		var seqs []int64
		cursor := int64(0)
		for page := 0; page < 10; page++ {
			r := sync(t, s, u, cursor, store.SyncChanges{}, 3)
			for _, c := range r.Changes {
				seqs = append(seqs, c.Seq)
			}
			if len(r.Changes) > 3 {
				t.Fatalf("page of %d with limit 3", len(r.Changes))
			}
			if len(r.Changes) > 0 && r.Cursor != r.Changes[len(r.Changes)-1].Seq {
				t.Fatalf("cursor %d, last seq %d", r.Cursor, r.Changes[len(r.Changes)-1].Seq)
			}
			cursor = r.Cursor
			if !r.More {
				break
			}
			if len(r.Changes) != 3 {
				t.Fatalf("more with a short page of %d", len(r.Changes))
			}
		}
		// Stored writes: 1 sub(0), 2 ep(1), 3 queue, 4 setting, 5 ep(4), 6 sub(5),
		// 7 setting (replaces 4), 8 ep(7), 9 queue (replaces 3), 10 setting
		// (replaces 7). Live items by seq: 1, 2, 5, 6, 8, 9, 10.
		want := []int64{1, 2, 5, 6, 8, 9, 10}
		if fmt.Sprint(seqs) != fmt.Sprint(want) {
			t.Errorf("seqs over the pages = %v, want %v", seqs, want)
		}
		if cursor != 10 {
			t.Errorf("final cursor = %d, want 10", cursor)
		}
		r := sync(t, s, u, 10, store.SyncChanges{}, 3)
		if r.Cursor != 10 || r.More || len(r.Changes) != 0 {
			t.Errorf("after the end: %+v", r)
		}
	})

	sub("pages include podcast settings in sequence order", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		podcast := func(i int) store.SyncChanges {
			return store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{{FeedURL: fmt.Sprintf("https://p%d.example/rss", i), SkipIntroSeconds: 5, SyncStamp: stamp(base, "d")}}}
		}
		sync(t, s, u, 0, syncKinds[0].put(1, stamp(base, "d")), 500) // 1
		sync(t, s, u, 0, podcast(1), 500)                            // 2
		sync(t, s, u, 0, syncKinds[1].put(1, stamp(base, "d")), 500) // 3
		sync(t, s, u, 0, podcast(2), 500)                            // 4
		sync(t, s, u, 0, podcast(1), 500)                            // equal stamp: nothing
		sync(t, s, u, 0, podcast(3), 500)                            // 5
		sync(t, s, u, 0, syncKinds[3].put(5, stamp(base, "d")), 500) // 6
		var got []string
		cursor := int64(0)
		for page := 0; page < 10; page++ {
			r := sync(t, s, u, cursor, store.SyncChanges{}, 2)
			for _, c := range r.Changes {
				got = append(got, fmt.Sprintf("%d:%s", c.Seq, changeID(c)))
			}
			cursor = r.Cursor
			if !r.More {
				break
			}
		}
		want := "[1:sub:https://f.example/rss 2:podcast:https://p1.example/rss 3:ep:https://f.example/rss|g1 4:podcast:https://p2.example/rss 5:podcast:https://p3.example/rss 6:setting:skip_back_seconds]"
		if fmt.Sprint(got) != want || cursor != 6 {
			t.Errorf("pages = %v cursor %d, want %s cursor 6", got, cursor, want)
		}
	})

	sub("a page of exactly the limit has no more", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		sync(t, s, u, 0, store.SyncChanges{Subscriptions: []store.SyncSubscription{
			{FeedURL: "https://a.example/rss", SyncStamp: stamp(base, "d")}, {FeedURL: "https://b.example/rss", SyncStamp: stamp(base, "d")},
		}}, 500)
		r := sync(t, s, u, 0, store.SyncChanges{}, 2)
		if len(r.Changes) != 2 || r.More || r.Cursor != 2 {
			t.Errorf("result = cursor %d more %v, %d changes", r.Cursor, r.More, len(r.Changes))
		}
	})

	sub("a cursor beyond the last sequence is refused and nothing is applied", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		in := syncKinds[0].put(1, stamp(base, "d"))
		_, err := s.Sync(ctx, store.SyncParams{UserID: u.ID, Cursor: 1, Changes: in, Now: t0, Limit: 500})
		if !errors.Is(err, store.ErrInvalidCursor) {
			t.Fatalf("fresh account, cursor 1: %v, want ErrInvalidCursor", err)
		}
		if got := pull(t, s, u); len(got) != 0 {
			t.Fatalf("refused request stored %d items", len(got))
		}
		sync(t, s, u, 0, in, 500)
		_, err = s.Sync(ctx, store.SyncParams{UserID: u.ID, Cursor: 2, Changes: syncKinds[1].put(2, stamp(base, "d")), Now: t0, Limit: 500})
		if !errors.Is(err, store.ErrInvalidCursor) {
			t.Fatalf("cursor 2 of 1: %v, want ErrInvalidCursor", err)
		}
		if got := pull(t, s, u); len(got) != 1 {
			t.Fatalf("refused request changed the account: %d items", len(got))
		}
		// The next accepted change still gets seq 2: a refusal burns no number.
		if r := sync(t, s, u, 1, syncKinds[1].put(2, stamp(base, "d")), 500); r.Cursor != 2 {
			t.Errorf("cursor after the refusal = %d, want 2", r.Cursor)
		}
		if r := sync(t, s, u, 2, store.SyncChanges{}, 500); r.Cursor != 2 || len(r.Changes) != 0 {
			t.Errorf("cursor equal to the last sequence: %+v", r)
		}
	})

	sub("accounts do not see each other's items", func(t *testing.T, s store.Store) {
		a, b := user(t, s, "a@example.com"), user(t, s, "b@example.com")
		sync(t, s, a, 0, syncKinds[0].put(1, stamp(base, "d")), 500)
		if got := pull(t, s, b); len(got) != 0 {
			t.Errorf("b sees %d items of a", len(got))
		}
		r := sync(t, s, b, 0, syncKinds[0].put(9, stamp(base-1000, "d")), 500)
		if r.Cursor != 1 || len(r.Changes) != 1 || r.Changes[0].Subscription.Title != "9" {
			t.Errorf("b's own first item: %+v", r)
		}
		if got := pull(t, s, a); len(got) != 1 || got[0].Subscription.Title != "1" {
			t.Errorf("a's item changed: %+v", got)
		}
	})

	sub("an unknown account is not found", func(t *testing.T, s store.Store) {
		for _, id := range []string{noUser, "not-a-uuid"} {
			_, err := s.Sync(ctx, store.SyncParams{UserID: id, Changes: syncKinds[0].put(1, stamp(base, "d")), Now: t0, Limit: 500})
			if !errors.Is(err, store.ErrNotFound) {
				t.Errorf("user %q: %v, want ErrNotFound", id, err)
			}
		}
	})

	sub("deleting the account deletes its synced items", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		other := user(t, s, "b@example.com")
		for _, k := range syncKinds {
			sync(t, s, u, 0, k.put(1, stamp(base, "d")), 500)
		}
		sync(t, s, u, 0, store.SyncChanges{ListeningStats: []store.SyncListeningStat{statEntry("https://f.example/rss", "2026-11-24", 1, stamp(base, "d"))}}, 500)
		sync(t, s, u, 0, store.SyncChanges{EpisodeArchive: []store.SyncEpisodeArchive{{FeedURL: "https://f.example/rss", GUID: "g", Archived: true, SyncStamp: stamp(base, "d")}}}, 500)
		sync(t, s, other, 0, syncKinds[0].put(1, stamp(base, "d")), 500)
		if err := s.DeleteUser(ctx, u.ID); err != nil {
			t.Fatal(err)
		}
		if _, err := s.Sync(ctx, store.SyncParams{UserID: u.ID, Now: t0, Limit: 500}); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("sync after deletion: %v, want ErrNotFound", err)
		}
		if got := pull(t, s, other); len(got) != 1 {
			t.Errorf("another account lost items: %d", len(got))
		}
		again := user(t, s, "a@example.com") // the same address starts empty
		if again.ID == u.ID {
			t.Fatal("same user id after deletion")
		}
		if r := sync(t, s, again, 0, store.SyncChanges{}, 500); r.Cursor != 0 || len(r.Changes) != 0 {
			t.Errorf("re-created account is not empty: %+v", r)
		}
	})

	sub("concurrent syncs of one user serialize with unique increasing sequence numbers", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		const workers, each = 8, 10
		var wg gosync.WaitGroup
		errs := make(chan error, workers)
		results := make([]store.SyncResult, workers)
		for w := 0; w < workers; w++ {
			wg.Go(func() {
				var ch store.SyncChanges
				for i := 0; i < each; i++ {
					ch.EpisodeStates = append(ch.EpisodeStates, store.SyncEpisodeState{
						FeedURL: "https://f.example/rss", GUID: fmt.Sprintf("w%d-%d", w, i), PositionMS: int64(i), SyncStamp: stamp(base, fmt.Sprintf("dev%d", w))})
				}
				// Contended item: every worker writes the same subscription.
				ch.Subscriptions = []store.SyncSubscription{{FeedURL: "https://shared.example/rss", Title: strconv.Itoa(w), SyncStamp: stamp(base+int64(w), "d")}}
				r, err := s.Sync(ctx, store.SyncParams{UserID: u.ID, Changes: ch, Now: t0, Limit: 1000})
				if err != nil {
					errs <- err
					return
				}
				results[w] = r
			})
		}
		wg.Wait()
		close(errs)
		for err := range errs {
			t.Fatalf("concurrent Sync: %v", err)
		}
		// Each request ran alone: its own accepted items are numbered in
		// request order without a gap inside the request.
		for w, r := range results {
			own := 0
			for _, c := range r.Changes {
				if c.EpisodeState != nil && c.EpisodeState.DeviceID == fmt.Sprintf("dev%d", w) {
					own++
				}
			}
			if own != each {
				t.Errorf("worker %d got %d of its own %d items back", w, own, each)
			}
		}
		final := pull(t, s, u)
		if len(final) != workers*each+1 {
			t.Fatalf("%d items, want %d", len(final), workers*each+1)
		}
		seen := map[int64]bool{}
		var seqs []int64
		for _, c := range final {
			if seen[c.Seq] {
				t.Fatalf("seq %d appears twice", c.Seq)
			}
			seen[c.Seq] = true
			seqs = append(seqs, c.Seq)
		}
		if !sort.SliceIsSorted(seqs, func(i, j int) bool { return seqs[i] < seqs[j] }) {
			t.Errorf("not ordered by seq: %v", seqs)
		}
		// The 80 episodes were each stored once, the shared item once per
		// accepted write (at least once, at most once per worker), so the
		// highest number is between 81 and 88, and nothing above it exists.
		last := seqs[len(seqs)-1]
		if last < int64(workers*each+1) || last > int64(workers*each+workers) {
			t.Errorf("last seq = %d, want %d..%d", last, workers*each+1, workers*each+workers)
		}
		for _, c := range final {
			if c.Subscription != nil && c.Subscription.Title != strconv.Itoa(workers-1) {
				t.Errorf("shared item = %q, want the newest stamp (worker %d)", c.Subscription.Title, workers-1)
			}
		}
		if r := sync(t, s, u, last, store.SyncChanges{}, 1000); r.Cursor != last || len(r.Changes) != 0 {
			t.Errorf("after all syncs: %+v, want cursor %d and nothing", r, last)
		}
	})

	sub("syncs racing account deletion fail with nothing but not found", func(t *testing.T, s store.Store) {
		const rounds = 6
		for round := 0; round < rounds; round++ {
			u := user(t, s, fmt.Sprintf("race%d@example.com", round))
			// Items already stored, so the cascade has rows to delete while the
			// syncs hold the same ones.
			sync(t, s, u, 0, store.SyncChanges{
				Subscriptions: []store.SyncSubscription{{FeedURL: "https://f.example/rss", Title: "t", SyncStamp: stamp(base, "d")}},
				EpisodeStates: []store.SyncEpisodeState{{FeedURL: "https://f.example/rss", GUID: "g", SyncStamp: stamp(base, "d")}},
			}, 500)
			var wg gosync.WaitGroup
			errs := make(chan error, 32)
			for w := 0; w < 4; w++ {
				wg.Go(func() {
					for i := 0; i < 5; i++ {
						ch := store.SyncChanges{
							Subscriptions: []store.SyncSubscription{{FeedURL: fmt.Sprintf("https://f%d-%d.example/rss", w, i), Title: "t", SyncStamp: stamp(base, "d")}},
							EpisodeStates: []store.SyncEpisodeState{{FeedURL: "https://f.example/rss", GUID: fmt.Sprintf("g%d-%d", w, i), SyncStamp: stamp(base, "d")}},
						}
						_, err := s.Sync(ctx, store.SyncParams{UserID: u.ID, Changes: ch, Now: t0, Limit: 500})
						if err != nil && !errors.Is(err, store.ErrNotFound) {
							errs <- err
						}
					}
				})
			}
			wg.Go(func() {
				if err := s.DeleteUser(ctx, u.ID); err != nil {
					errs <- err
				}
			})
			wg.Wait()
			close(errs)
			for err := range errs {
				t.Fatalf("round %d: %v", round, err)
			}
			if _, err := s.GetUser(ctx, u.ID); !errors.Is(err, store.ErrNotFound) {
				t.Fatalf("round %d: user survived: %v", round, err)
			}
			if _, err := s.Sync(ctx, store.SyncParams{UserID: u.ID, Now: t0, Limit: 500}); !errors.Is(err, store.ErrNotFound) {
				t.Fatalf("round %d: sync after deletion: %v", round, err)
			}
		}
	})

	sub("history round trips its snapshot, an absent published_at and a tombstone", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		withPub := histEntry("https://f.example/rss", "a", 100, stamp(base, "d"))
		noPub := histEntry("https://f.example/rss", "b", 200, stamp(base, "d"))
		noPub.PublishedAt, noPub.ImageURL = nil, ""
		tomb := histEntry("https://f.example/rss", "c", 300, stamp(base, "d"))
		tomb.Removed = true
		r := sync(t, s, u, 0, store.SyncChanges{History: []store.SyncHistory{withPub, noPub, tomb}}, 500)
		if len(r.Changes) != 3 || r.Cursor != 3 {
			t.Fatalf("changes = %d, cursor %d", len(r.Changes), r.Cursor)
		}
		for i, want := range []store.SyncHistory{withPub, noPub, tomb} {
			got := r.Changes[i].History
			if got == nil || got.FeedURL != want.FeedURL || got.GUID != want.GUID || got.ListenedAt != want.ListenedAt ||
				got.EpisodeTitle != want.EpisodeTitle || got.PodcastTitle != want.PodcastTitle || got.ImageURL != want.ImageURL ||
				got.EnclosureURL != want.EnclosureURL || got.DurationMS != want.DurationMS || got.Removed != want.Removed ||
				got.SyncStamp != want.SyncStamp || (got.PublishedAt == nil) != (want.PublishedAt == nil) ||
				(got.PublishedAt != nil && *got.PublishedAt != *want.PublishedAt) {
				t.Errorf("item %d = %+v, want %+v", i, got, want)
			}
		}
		if again := sync(t, s, u, 0, store.SyncChanges{}, 500); len(again.Changes) != 3 {
			t.Errorf("pull = %d items", len(again.Changes))
		}
	})

	sub("a far-future history listened_at is stored as the server clock plus two minutes and a retry changes nothing", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		f := "https://f.example/rss"
		bound := t0.Add(store.SyncClockSkew).UnixMilli()
		entry := histEntry(f, "far", 9_000_000_000_000_000, stamp(base, "d"))
		sync(t, s, u, 0, store.SyncChanges{History: []store.SyncHistory{entry, histEntry(f, "edge", bound, stamp(base, "d")), histEntry(f, "ok", 100, stamp(base, "d"))}}, 500)
		listened := func() map[string]int64 {
			m := map[string]int64{}
			for _, c := range pull(t, s, u) {
				if c.History != nil {
					m[c.History.GUID] = c.History.ListenedAt
				}
			}
			return m
		}
		if got := listened(); got["far"] != bound || got["edge"] != bound || got["ok"] != 100 {
			t.Fatalf("listened_at = %v, want far and edge %d, ok 100", got, bound)
		}
		before := pull(t, s, u)
		last := before[len(before)-1].Seq
		// An identical retry later (equal stamp) changes nothing, whatever the clock.
		_, err := s.Sync(ctx, store.SyncParams{UserID: u.ID, Now: t0.Add(time.Hour), Limit: 500, Cursor: last, Changes: store.SyncChanges{History: []store.SyncHistory{entry}}})
		if err != nil {
			t.Fatal(err)
		}
		if r := sync(t, s, u, last, store.SyncChanges{}, 500); r.Cursor != last || len(r.Changes) != 0 {
			t.Fatalf("a retry changed the row: %+v", r)
		}
		if got := listened(); got["far"] != bound {
			t.Fatalf("listened_at after the retry = %v, want %d", got, bound)
		}
	})
	sub("listening stats round trip their counters and are keyed by day, feed and device", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		f := "https://f.example/rss"
		items := []store.SyncListeningStat{
			statEntry(f, "2026-11-24", 100, stamp(base, "d1")),
			statEntry(f, "2026-11-24", 200, stamp(base, "d2")),                       // same day and feed, another device
			statEntry(f, "2026-11-25", 300, stamp(base, "d1")),                       // another day
			statEntry("https://g.example/rss", "2026-11-24", 400, stamp(base, "d1")), // another feed
		}
		r := sync(t, s, u, 0, store.SyncChanges{ListeningStats: items}, 500)
		if len(r.Changes) != 4 || r.Cursor != 4 {
			t.Fatalf("changes = %d, cursor %d", len(r.Changes), r.Cursor)
		}
		for i, want := range items {
			if got := r.Changes[i].ListeningStat; got == nil || *got != want {
				t.Errorf("item %d = %+v, want %+v", i, got, want)
			}
		}
		// A newer stamp for one key replaces that item only, whole.
		upd := statEntry(f, "2026-11-24", 150, stamp(base+1, "d1"))
		r = sync(t, s, u, 4, store.SyncChanges{ListeningStats: []store.SyncListeningStat{upd, statEntry(f, "2026-11-25", 1, stamp(base-1, "d1"))}}, 500)
		if len(r.Changes) != 1 || r.Cursor != 5 || r.Changes[0].ListeningStat == nil || *r.Changes[0].ListeningStat != upd {
			t.Fatalf("update = %+v", r)
		}
		if got := pull(t, s, u); len(got) != 4 {
			t.Errorf("pull = %d items, want 4", len(got))
		}
	})

	sub("last writer wins for a listening stat, the device being part of its key", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		f := "https://f.example/rss"
		put := func(n int64, st store.SyncStamp) store.SyncResult {
			return sync(t, s, u, 0, store.SyncChanges{ListeningStats: []store.SyncListeningStat{statEntry(f, "2026-11-24", n, st)}}, 500)
		}
		stored := func(dev string) (int64, int64) {
			for _, c := range pull(t, s, u) {
				if c.ListeningStat != nil && c.ListeningStat.DeviceID == dev {
					return c.ListeningStat.ListenedMS, c.Seq
				}
			}
			t.Fatalf("no item of %s", dev)
			return 0, 0
		}
		put(1, stamp(base, "a"))
		if n, seq := stored("a"); n != 1 || seq != 1 {
			t.Fatalf("first write = %d seq %d", n, seq)
		}
		put(2, stamp(base+1, "a")) // newer wins
		if n, seq := stored("a"); n != 2 || seq != 2 {
			t.Fatalf("newer = %d seq %d", n, seq)
		}
		for _, old := range []int64{base, base + 1} { // older and equal stamps change nothing
			put(9, stamp(old, "a"))
			if n, seq := stored("a"); n != 2 || seq != 2 {
				t.Fatalf("stamp %d applied: %d seq %d", old, n, seq)
			}
		}
		// Another device is another item, never a competitor.
		put(5, stamp(base-100, "b"))
		if n, seq := stored("b"); n != 5 || seq != 3 {
			t.Fatalf("other device = %d seq %d", n, seq)
		}
		if n, _ := stored("a"); n != 2 {
			t.Fatalf("a changed to %d", n)
		}
	})

	sub("listening stats at the counter and day limits round trip", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		const max = int64(1)<<53 - 1
		e := store.SyncListeningStat{Day: "9999-12-31", FeedURL: "https://f.example/rss", ListenedMS: max, SpeedSavedMS: max, SkipSavedMS: max, SyncStamp: stamp(base, "d")}
		z := store.SyncListeningStat{Day: "2000-01-01", FeedURL: "https://f.example/rss", SyncStamp: stamp(base, "d")}
		r := sync(t, s, u, 0, store.SyncChanges{ListeningStats: []store.SyncListeningStat{e, z}}, 500)
		if len(r.Changes) != 2 || *r.Changes[0].ListeningStat != e || *r.Changes[1].ListeningStat != z {
			t.Fatalf("changes = %+v", r.Changes)
		}
	})

	sub("listening stats keep trim_saved_ms, zero by default, at the limit, and merge whole by the stamp", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		const max = int64(1)<<53 - 1
		const feed = "https://f.example/rss"
		a := store.SyncListeningStat{Day: "2026-11-24", FeedURL: feed, ListenedMS: 1, SpeedSavedMS: 2, SkipSavedMS: 3, TrimSavedMS: 4, SyncStamp: stamp(base, "d")}
		z := store.SyncListeningStat{Day: "2026-11-23", FeedURL: feed, ListenedMS: 1, SyncStamp: stamp(base, "d")}
		m := store.SyncListeningStat{Day: "2026-11-22", FeedURL: feed, TrimSavedMS: max, SyncStamp: stamp(base, "d")}
		r := sync(t, s, u, 0, store.SyncChanges{ListeningStats: []store.SyncListeningStat{a, z, m}}, 500)
		if len(r.Changes) != 3 || *r.Changes[0].ListeningStat != a || r.Changes[1].ListeningStat.TrimSavedMS != 0 || *r.Changes[2].ListeningStat != m {
			t.Fatalf("changes = %+v", r.Changes)
		}
		// Same row, last write wins as a whole item: an older stamp changes nothing, a newer one replaces every counter.
		old := a
		old.TrimSavedMS, old.SyncStamp = 99, stamp(base-1, "d")
		if r := sync(t, s, u, 3, store.SyncChanges{ListeningStats: []store.SyncListeningStat{old}}, 500); len(r.Changes) != 0 || r.Cursor != 3 {
			t.Fatalf("older stamp applied: %+v", r)
		}
		newer := a
		newer.TrimSavedMS, newer.SyncStamp = 0, stamp(base+1, "d")
		r = sync(t, s, u, 3, store.SyncChanges{ListeningStats: []store.SyncListeningStat{newer}}, 500)
		if len(r.Changes) != 1 || *r.Changes[0].ListeningStat != newer || r.Cursor != 4 {
			t.Fatalf("newer stamp: %+v", r)
		}
	})

	sub("podcast settings keep trim_level and voice_boost, null by default, replaced whole by the stamp", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		str := func(v string) *string { return &v }
		flag := func(v bool) *bool { return &v }
		var items []store.SyncPodcastSettings
		for i, l := range []*string{nil, str("off"), str("light"), str("medium"), str("strong")} {
			items = append(items, store.SyncPodcastSettings{FeedURL: fmt.Sprintf("https://p%d.example/rss", i), TrimLevel: l, SyncStamp: stamp(base, "d")})
		}
		items = append(items,
			store.SyncPodcastSettings{FeedURL: "https://boost-on.example/rss", VoiceBoost: flag(true), SyncStamp: stamp(base, "d")},
			store.SyncPodcastSettings{FeedURL: "https://boost-off.example/rss", VoiceBoost: flag(false), SyncStamp: stamp(base, "d")})
		r := sync(t, s, u, 0, store.SyncChanges{PodcastSettings: items}, 500)
		if len(r.Changes) != 7 {
			t.Fatalf("%d changes", len(r.Changes))
		}
		for i, it := range items {
			got := r.Changes[i].PodcastSettings
			if got == nil || !reflect.DeepEqual(got.TrimLevel, it.TrimLevel) || !reflect.DeepEqual(got.VoiceBoost, it.VoiceBoost) {
				t.Errorf("item %d = %+v, want trim %v boost %v", i, got, it.TrimLevel, it.VoiceBoost)
			}
		}
		// Whole item: a newer item with null clears them, an older one is ignored.
		feed := items[3].FeedURL
		older := store.SyncPodcastSettings{FeedURL: feed, TrimLevel: str("strong"), VoiceBoost: flag(true), SyncStamp: stamp(base-1, "d")}
		if r := sync(t, s, u, 7, store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{older}}, 500); len(r.Changes) != 0 || r.Cursor != 7 {
			t.Fatalf("older stamp applied: %+v", r)
		}
		newer := store.SyncPodcastSettings{FeedURL: feed, SkipIntroSeconds: 5, SyncStamp: stamp(base+1, "d")}
		r = sync(t, s, u, 7, store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{newer}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].PodcastSettings.TrimLevel != nil || r.Changes[0].PodcastSettings.VoiceBoost != nil || r.Changes[0].PodcastSettings.SkipIntroSeconds != 5 {
			t.Fatalf("newer stamp: %+v", r.Changes)
		}
	})

	sub("podcast settings keep skip_sponsor_chapters, null by default, replaced whole by the stamp", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		flag := func(v bool) *bool { return &v }
		items := []store.SyncPodcastSettings{
			{FeedURL: "https://unset.example/rss", SyncStamp: stamp(base, "d")},
			{FeedURL: "https://on.example/rss", SkipSponsorChapters: flag(true), SyncStamp: stamp(base, "d")},
			{FeedURL: "https://off.example/rss", SkipSponsorChapters: flag(false), SyncStamp: stamp(base, "d")},
		}
		r := sync(t, s, u, 0, store.SyncChanges{PodcastSettings: items}, 500)
		if len(r.Changes) != 3 {
			t.Fatalf("%d changes", len(r.Changes))
		}
		for i, it := range items {
			got := r.Changes[i].PodcastSettings
			if got == nil || !reflect.DeepEqual(got.SkipSponsorChapters, it.SkipSponsorChapters) {
				t.Errorf("item %d = %+v, want %v", i, got, it.SkipSponsorChapters)
			}
		}
		feed := items[1].FeedURL
		older := store.SyncPodcastSettings{FeedURL: feed, SkipSponsorChapters: flag(false), SyncStamp: stamp(base-1, "d")}
		if r := sync(t, s, u, 3, store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{older}}, 500); len(r.Changes) != 0 || r.Cursor != 3 {
			t.Fatalf("older stamp applied: %+v", r)
		}
		newer := store.SyncPodcastSettings{FeedURL: feed, SkipIntroSeconds: 5, SyncStamp: stamp(base+1, "d")}
		r = sync(t, s, u, 3, store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{newer}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].PodcastSettings.SkipSponsorChapters != nil || r.Changes[0].PodcastSettings.SkipIntroSeconds != 5 {
			t.Fatalf("newer stamp: %+v", r.Changes)
		}
	})

	sub("smart lists are keyed by id, round trip their fields and never touch the other kinds", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		const feed = "https://a.example/rss"
		sync(t, s, u, 0, store.SyncChanges{EpisodeArchive: []store.SyncEpisodeArchive{{FeedURL: feed, GUID: "g", Archived: true, SyncStamp: stamp(base, "d1")}}}, 500)
		other := "11111111-2222-4333-8444-555555555555"
		a := smartListEntry(smartListID, "Commute", stamp(base+5, "d2"))
		b := smartListEntry(other, "Gym", stamp(base, "d1"))
		b.Colour, b.Removed = "violet", true
		r := sync(t, s, u, 1, store.SyncChanges{SmartList: []store.SyncSmartList{a, b}}, 500)
		if len(r.Changes) != 2 || r.Cursor != 3 {
			t.Fatalf("cursor %d, %d changes", r.Cursor, len(r.Changes))
		}
		for i, w := range []store.SyncSmartList{a, b} {
			got := r.Changes[i].SmartList
			if got == nil || got.ID != w.ID || got.Name != w.Name || got.Colour != w.Colour || got.Removed != w.Removed || got.SyncStamp != w.SyncStamp ||
				!sameJSON(got.Definition, w.Definition) || r.Changes[i].Seq != int64(i+2) {
				t.Errorf("item %d = %+v seq %d, want %+v seq %d", i, got, r.Changes[i].Seq, w, i+2)
			}
		}
		if changeID(r.Changes[0]) != "smartlist:"+smartListID {
			t.Errorf("changeID = %s", changeID(r.Changes[0]))
		}
		all := pull(t, s, u)
		if len(all) != 3 || all[0].EpisodeArchive == nil || all[0].Seq != 1 || all[0].EpisodeArchive.DeviceID != "d1" {
			t.Errorf("episode archive changed: %+v", all[0])
		}
		// A returned change is a copy: changing it does not change the store.
		r.Changes[0].SmartList.Definition[0] = 'x'
		if got := pull(t, s, u); !sameJSON(got[1].SmartList.Definition, []byte(smartListDefinition)) {
			t.Errorf("stored definition changed through a result: %s", got[1].SmartList.Definition)
		}
	})

	sub("last writer wins for a smart list, whole item, the tombstone included", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		put := func(name string, removed bool, st store.SyncStamp) {
			e := smartListEntry(smartListID, name, st)
			e.Removed = removed
			sync(t, s, u, 0, store.SyncChanges{SmartList: []store.SyncSmartList{e}}, 500)
		}
		stored := func() (string, bool, int64) {
			ch := pull(t, s, u)
			if len(ch) != 1 || ch[0].SmartList == nil {
				t.Fatalf("changes = %+v", ch)
			}
			return ch[0].SmartList.Name, ch[0].SmartList.Removed, ch[0].Seq
		}
		put("first", false, stamp(base, "b"))
		put("old", false, stamp(base-1, "z")) // older loses, takes no seq
		put("equal", true, stamp(base, "b"))  // equal changes nothing
		put("small", true, stamp(base, "A"))  // same time, smaller device id loses
		if n, rm, seq := stored(); n != "first" || rm || seq != 1 {
			t.Fatalf("losers applied: %s %v seq %d", n, rm, seq)
		}
		put("second", true, stamp(base, "c")) // same time, greater device id wins
		if n, rm, seq := stored(); n != "second" || !rm || seq != 2 {
			t.Fatalf("greater device id: %s %v seq %d", n, rm, seq)
		}
		put("third", false, stamp(base+1, "a")) // newer wins, resurrecting it
		if n, rm, seq := stored(); n != "third" || rm || seq != 3 {
			t.Fatalf("newer: %s %v seq %d", n, rm, seq)
		}
	})

	sub("smart list updated_at is clamped to the server clock plus two minutes", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		r := sync(t, s, u, 0, store.SyncChanges{SmartList: []store.SyncSmartList{smartListEntry(smartListID, "n", stamp(base+time.Hour.Milliseconds(), "d"))}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].SmartList.UpdatedAt != t0.UnixMilli() {
			t.Fatalf("changes = %+v, want updated_at %d", r.Changes, t0.UnixMilli())
		}
	})

	sub("smart lists of one account are invisible to another", func(t *testing.T, s store.Store) {
		a, b := user(t, s, "a@example.com"), user(t, s, "b@example.com")
		sync(t, s, a, 0, store.SyncChanges{SmartList: []store.SyncSmartList{smartListEntry(smartListID, "a", stamp(base, "d"))}}, 500)
		r := sync(t, s, b, 0, store.SyncChanges{SmartList: []store.SyncSmartList{smartListEntry(smartListID, "b", stamp(base-10, "d"))}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].SmartList.Name != "b" || r.Cursor != 1 {
			t.Fatalf("b = %+v", r)
		}
		if got := pull(t, s, a); len(got) != 1 || got[0].SmartList.Name != "a" {
			t.Fatalf("a = %+v", got)
		}
	})
	sub("bookmarks are keyed by id, round trip their fields and never touch the other kinds", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		sync(t, s, u, 0, store.SyncChanges{EpisodeStates: []store.SyncEpisodeState{{FeedURL: "https://f.example/rss", GUID: "g1", PositionMS: 5, SyncStamp: stamp(base, "d1")}}}, 500)
		other := "11111111-2222-4333-8444-555555555555"
		long := strings.Repeat("🎧", 1000) // 1000 characters, 4000 bytes
		a := bookmarkEntry(bookmarkID, 61000, "line one\nline two", stamp(base+5, "d2"))
		b := bookmarkEntry(other, 61000, "", stamp(base, "d1")) // same episode and position as a: a separate item
		b.Removed = true
		c := bookmarkEntry("22222222-2222-4333-8444-555555555555", 0, long, stamp(base, "d1"))
		c.CreatedAt = 0
		d := bookmarkEntry("33333333-2222-4333-8444-555555555555", 1<<53-1, "x", stamp(base, "d1"))
		d.CreatedAt = 5
		r := sync(t, s, u, 1, store.SyncChanges{Bookmark: []store.SyncBookmark{a, b, c, d}}, 500)
		if len(r.Changes) != 4 || r.Cursor != 5 {
			t.Fatalf("cursor %d, %d changes", r.Cursor, len(r.Changes))
		}
		for i, w := range []store.SyncBookmark{a, b, c, d} {
			if got := r.Changes[i].Bookmark; got == nil || *got != w || r.Changes[i].Seq != int64(i+2) {
				t.Errorf("item %d = %+v seq %d, want %+v seq %d", i, got, r.Changes[i].Seq, w, i+2)
			}
		}
		if changeID(r.Changes[0]) != "bookmark:"+bookmarkID {
			t.Errorf("changeID = %s", changeID(r.Changes[0]))
		}
		all := pull(t, s, u)
		if len(all) != 5 || all[0].EpisodeState == nil || all[0].Seq != 1 || all[0].EpisodeState.PositionMS != 5 || all[0].EpisodeState.DeviceID != "d1" {
			t.Errorf("episode state changed: %+v", all[0])
		}
	})

	sub("last writer wins for a bookmark, whole item, the tombstone included", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		put := func(pos int64, note string, removed bool, st store.SyncStamp) {
			e := bookmarkEntry(bookmarkID, pos, note, st)
			e.Removed = removed
			sync(t, s, u, 0, store.SyncChanges{Bookmark: []store.SyncBookmark{e}}, 500)
		}
		stored := func() (int64, string, bool, int64) {
			ch := pull(t, s, u)
			if len(ch) != 1 || ch[0].Bookmark == nil {
				t.Fatalf("changes = %+v", ch)
			}
			return ch[0].Bookmark.PositionMS, ch[0].Bookmark.Note, ch[0].Bookmark.Removed, ch[0].Seq
		}
		put(1, "first", false, stamp(base, "b"))
		put(2, "old", false, stamp(base-1, "z")) // older loses, takes no seq
		put(3, "equal", true, stamp(base, "b"))  // equal changes nothing
		put(4, "small", true, stamp(base, "A"))  // same time, smaller device id loses
		if p, n, rm, seq := stored(); p != 1 || n != "first" || rm || seq != 1 {
			t.Fatalf("losers applied: %d %s %v seq %d", p, n, rm, seq)
		}
		put(5, "second", true, stamp(base, "c")) // same time, greater device id wins
		if p, n, rm, seq := stored(); p != 5 || n != "second" || !rm || seq != 2 {
			t.Fatalf("greater device id: %d %s %v seq %d", p, n, rm, seq)
		}
		put(6, "", false, stamp(base+1, "a")) // newer wins, resurrecting it with the note cleared
		if p, n, rm, seq := stored(); p != 6 || n != "" || rm || seq != 3 {
			t.Fatalf("newer: %d %q %v seq %d", p, n, rm, seq)
		}
	})

	sub("bookmark updated_at and created_at are clamped to the server clock plus two minutes", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		e := bookmarkEntry(bookmarkID, 1, "n", stamp(base+time.Hour.Milliseconds(), "d"))
		e.CreatedAt = base + time.Hour.Milliseconds()
		okAt := bookmarkEntry("11111111-2222-4333-8444-555555555555", 1, "n", stamp(base+store.SyncClockSkew.Milliseconds(), "d"))
		okAt.CreatedAt = base + store.SyncClockSkew.Milliseconds()
		r := sync(t, s, u, 0, store.SyncChanges{Bookmark: []store.SyncBookmark{e, okAt}}, 500)
		if len(r.Changes) != 2 {
			t.Fatalf("changes = %+v", r.Changes)
		}
		if g := r.Changes[0].Bookmark; g.UpdatedAt != t0.UnixMilli() || g.CreatedAt != base+store.SyncClockSkew.Milliseconds() {
			t.Errorf("clamped = updated %d created %d, want %d and %d", g.UpdatedAt, g.CreatedAt, t0.UnixMilli(), base+store.SyncClockSkew.Milliseconds())
		}
		if g := r.Changes[1].Bookmark; g.UpdatedAt != okAt.UpdatedAt || g.CreatedAt != okAt.CreatedAt {
			t.Errorf("at the limit changed: %+v", g)
		}
	})

	sub("bookmarks of one account are invisible to another", func(t *testing.T, s store.Store) {
		a, b := user(t, s, "a@example.com"), user(t, s, "b@example.com")
		sync(t, s, a, 0, store.SyncChanges{Bookmark: []store.SyncBookmark{bookmarkEntry(bookmarkID, 1, "a", stamp(base, "d"))}}, 500)
		r := sync(t, s, b, 0, store.SyncChanges{Bookmark: []store.SyncBookmark{bookmarkEntry(bookmarkID, 2, "b", stamp(base-10, "d"))}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].Bookmark.Note != "b" || r.Cursor != 1 {
			t.Fatalf("b = %+v", r)
		}
		if got := pull(t, s, a); len(got) != 1 || got[0].Bookmark.Note != "a" {
			t.Fatalf("a = %+v", got)
		}
	})
	sub("generated transcripts are keyed by id, round trip their fields and never touch the other kinds", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		sync(t, s, u, 0, store.SyncChanges{Bookmark: []store.SyncBookmark{bookmarkEntry(bookmarkID, 5, "n", stamp(base, "d1"))}}, 500)
		a := transcriptEntry(blobIDA, 5<<20, stamp(base+5, "d2"))
		b := transcriptEntry(blobIDB, 0, stamp(base, "d1")) // same episode as a: its own id, its own item
		b.Removed = true
		b.Language, b.Model, b.CreatedAt = "", strings.Repeat("é", 64), 0
		r := sync(t, s, u, 1, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{a, b}}, 500)
		if len(r.Changes) != 2 || r.Cursor != 3 {
			t.Fatalf("cursor %d, %d changes", r.Cursor, len(r.Changes))
		}
		for i, w := range []store.SyncGeneratedTranscript{a, b} {
			if got := r.Changes[i].GeneratedTranscript; got == nil || *got != w || r.Changes[i].Seq != int64(i+2) {
				t.Errorf("item %d = %+v seq %d, want %+v", i, got, r.Changes[i].Seq, w)
			}
		}
		if changeID(r.Changes[0]) != "transcript:"+blobIDA {
			t.Errorf("changeID = %s", changeID(r.Changes[0]))
		}
		if all := pull(t, s, u); len(all) != 3 || all[0].Bookmark == nil || all[0].Bookmark.PositionMS != 5 {
			t.Errorf("bookmark changed: %+v", all)
		}
	})

	sub("podcast settings keep auto_transcribe, null by default, replaced whole by the stamp", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		mode := func(v string) *string { return &v }
		items := []store.SyncPodcastSettings{
			{FeedURL: "https://unset.example/rss", SyncStamp: stamp(base, "d")},
			{FeedURL: "https://always.example/rss", AutoTranscribe: mode("always"), SyncStamp: stamp(base, "d")},
			{FeedURL: "https://never.example/rss", AutoTranscribe: mode("never"), SyncStamp: stamp(base, "d")},
		}
		r := sync(t, s, u, 0, store.SyncChanges{PodcastSettings: items}, 500)
		if len(r.Changes) != 3 {
			t.Fatalf("%d changes", len(r.Changes))
		}
		for i, it := range items {
			got := r.Changes[i].PodcastSettings
			if got == nil || !reflect.DeepEqual(got.AutoTranscribe, it.AutoTranscribe) {
				t.Errorf("item %d = %+v, want %v", i, got, it.AutoTranscribe)
			}
		}
		feed := items[1].FeedURL
		older := store.SyncPodcastSettings{FeedURL: feed, AutoTranscribe: mode("never"), SyncStamp: stamp(base-1, "d")}
		if r := sync(t, s, u, 3, store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{older}}, 500); len(r.Changes) != 0 || r.Cursor != 3 {
			t.Fatalf("older stamp applied: %+v", r)
		}
		newer := store.SyncPodcastSettings{FeedURL: feed, SkipIntroSeconds: 5, SyncStamp: stamp(base+1, "d")}
		r = sync(t, s, u, 3, store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{newer}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].PodcastSettings.AutoTranscribe != nil || r.Changes[0].PodcastSettings.SkipIntroSeconds != 5 {
			t.Fatalf("newer stamp: %+v", r.Changes)
		}
	})
	sub("episode sorts are their own kind: null by default, replaced whole by their own stamp, apart from the podcast settings", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		mode := func(v string) *string { return &v }
		feed := "https://sort.example/rss"
		// The podcast's other settings and its sort never share a stamp.
		r := sync(t, s, u, 0, store.SyncChanges{
			EpisodeSort:     []store.SyncEpisodeSort{{FeedURL: feed, Sort: mode("longest"), SyncStamp: stamp(base, "app")}, {FeedURL: "https://null.example/rss", SyncStamp: stamp(base, "app")}},
			PodcastSettings: []store.SyncPodcastSettings{{FeedURL: feed, SkipIntroSeconds: 10, SyncStamp: stamp(base+5, "legacy")}},
		}, 500)
		if len(r.Changes) != 3 {
			t.Fatalf("%d changes", len(r.Changes))
		}
		var got []store.SyncEpisodeSort
		for _, c := range r.Changes {
			if c.EpisodeSort != nil {
				got = append(got, *c.EpisodeSort)
			}
		}
		if len(got) != 2 || got[0].FeedURL != feed || got[0].Sort == nil || *got[0].Sort != "longest" || got[1].Sort != nil {
			t.Fatalf("sorts = %+v", got)
		}
		// A newer legacy podcast settings item leaves the sort alone.
		r = sync(t, s, u, 3, store.SyncChanges{PodcastSettings: []store.SyncPodcastSettings{{FeedURL: feed, SkipIntroSeconds: 45, SyncStamp: stamp(base+9, "legacy")}}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].EpisodeSort != nil {
			t.Fatalf("settings change touched the sort: %+v", r.Changes)
		}
		older := store.SyncEpisodeSort{FeedURL: feed, Sort: mode("oldest"), SyncStamp: stamp(base-1, "app")}
		if r := sync(t, s, u, 4, store.SyncChanges{EpisodeSort: []store.SyncEpisodeSort{older}}, 500); len(r.Changes) != 0 || r.Cursor != 4 {
			t.Fatalf("older stamp applied: %+v", r)
		}
		cleared := store.SyncEpisodeSort{FeedURL: feed, SyncStamp: stamp(base+1, "app")}
		r = sync(t, s, u, 4, store.SyncChanges{EpisodeSort: []store.SyncEpisodeSort{cleared}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].EpisodeSort == nil || r.Changes[0].EpisodeSort.Sort != nil {
			t.Fatalf("cleared = %+v", r.Changes)
		}
	})
	sub("radio favourites keep the station snapshot, order and tombstone, apart from every other kind", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		a := radioEntry("8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64", 0, stamp(base, "app"))
		b := radioEntry("curated:flaix", 1, stamp(base, "app"))
		b.Favicon, b.CountryCode, b.Languages, b.HLS = nil, nil, []string{}, true
		r := sync(t, s, u, 0, store.SyncChanges{RadioFavourite: []store.SyncRadioFavourite{a, b}}, 500)
		if len(r.Changes) != 2 || r.Cursor != 2 {
			t.Fatalf("changes = %d, cursor %d", len(r.Changes), r.Cursor)
		}
		for i, want := range []store.SyncRadioFavourite{a, b} {
			got := r.Changes[i].RadioFavourite
			if got == nil || !reflect.DeepEqual(*got, want) || r.Changes[i].Seq != int64(i+1) {
				t.Errorf("item %d = %+v (seq %d), want %+v", i, got, r.Changes[i].Seq, want)
			}
		}
		// Reorder and remove: the whole item is replaced by a newer stamp and takes a new seq.
		moved := b
		moved.Position, moved.SyncStamp = 0, stamp(base+1, "app")
		gone := a
		gone.Position, gone.Removed, gone.SyncStamp = 1, true, stamp(base+1, "app")
		r = sync(t, s, u, 2, store.SyncChanges{RadioFavourite: []store.SyncRadioFavourite{moved, gone}}, 500)
		if len(r.Changes) != 2 || r.Changes[0].Seq != 3 || r.Changes[1].Seq != 4 ||
			r.Changes[0].RadioFavourite.Position != 0 || !r.Changes[1].RadioFavourite.Removed {
			t.Fatalf("reorder and remove = %+v", r.Changes)
		}
		// An older stamp changes nothing and takes no seq.
		older := moved
		older.Name, older.SyncStamp = "Old", stamp(base-1, "app")
		if r := sync(t, s, u, 4, store.SyncChanges{RadioFavourite: []store.SyncRadioFavourite{older}}, 500); len(r.Changes) != 0 || r.Cursor != 4 {
			t.Fatalf("older stamp applied: %+v", r)
		}
		// A change of another kind does not touch a favourite.
		r = sync(t, s, u, 4, store.SyncChanges{EpisodeSort: []store.SyncEpisodeSort{{FeedURL: "https://f.example/rss", SyncStamp: stamp(base, "app")}}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].RadioFavourite != nil {
			t.Fatalf("other kind: %+v", r.Changes)
		}
		// Another account sees none of it.
		other := user(t, s, "b@example.com")
		if got := pull(t, s, other); len(got) != 0 {
			t.Errorf("another account sees %d items", len(got))
		}
	})
	sub("generated transcripts keep platform, null by default, replaced whole by the stamp", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		mac := "macos"
		a := transcriptEntry(blobIDA, 1, stamp(base, "d"))
		a.Platform = &mac
		b := transcriptEntry(blobIDB, 2, stamp(base, "d"))
		r := sync(t, s, u, 0, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{a, b}}, 500)
		if len(r.Changes) != 2 {
			t.Fatalf("%d changes", len(r.Changes))
		}
		if got := r.Changes[0].GeneratedTranscript; got == nil || got.Platform == nil || *got.Platform != "macos" {
			t.Errorf("a = %+v, want platform macos", got)
		}
		if got := r.Changes[1].GeneratedTranscript; got == nil || got.Platform != nil {
			t.Errorf("b = %+v, want no platform", got)
		}
		ios := "ios"
		older := transcriptEntry(blobIDA, 1, stamp(base-1, "d"))
		older.Platform = &ios
		if r := sync(t, s, u, 2, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{older}}, 500); len(r.Changes) != 0 || r.Cursor != 2 {
			t.Fatalf("older stamp applied: %+v", r)
		}
		newer := transcriptEntry(blobIDA, 1, stamp(base+1, "d"))
		r = sync(t, s, u, 2, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{newer}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].GeneratedTranscript.Platform != nil {
			t.Fatalf("newer stamp: %+v", r.Changes)
		}
	})

	sub("generated transcript updated_at and created_at are clamped to the server clock plus two minutes", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		e := transcriptEntry(blobIDA, 1, stamp(base+time.Hour.Milliseconds(), "d"))
		e.CreatedAt = base + time.Hour.Milliseconds()
		okAt := transcriptEntry(blobIDB, 1, stamp(base+store.SyncClockSkew.Milliseconds(), "d"))
		okAt.CreatedAt = base + store.SyncClockSkew.Milliseconds()
		r := sync(t, s, u, 0, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{e, okAt}}, 500)
		if len(r.Changes) != 2 {
			t.Fatalf("changes = %+v", r.Changes)
		}
		if g := r.Changes[0].GeneratedTranscript; g.UpdatedAt != base || g.CreatedAt != base+store.SyncClockSkew.Milliseconds() {
			t.Errorf("clamped = updated %d created %d", g.UpdatedAt, g.CreatedAt)
		}
		if g := r.Changes[1].GeneratedTranscript; g.UpdatedAt != okAt.UpdatedAt || g.CreatedAt != okAt.CreatedAt {
			t.Errorf("at the limit changed: %+v", g)
		}
	})

	sub("generated transcripts of one account are invisible to another", func(t *testing.T, s store.Store) {
		a, b := user(t, s, "a@example.com"), user(t, s, "b@example.com")
		sync(t, s, a, 0, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{transcriptEntry(blobIDA, 1, stamp(base, "d"))}}, 500)
		r := sync(t, s, b, 0, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{transcriptEntry(blobIDA, 2, stamp(base-10, "d"))}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].GeneratedTranscript.Size != 2 || r.Cursor != 1 {
			t.Fatalf("b = %+v", r)
		}
		if got := pull(t, s, a); len(got) != 1 || got[0].GeneratedTranscript.Size != 1 {
			t.Fatalf("a = %+v", got)
		}
	})

	sub("a stored generated transcript names its id for blob cleanup, once per request", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		live := transcriptEntry(blobIDA, 7, stamp(base, "d"))
		gone := transcriptEntry(blobIDB, 8, stamp(base, "d"))
		gone.Removed = true
		r := sync(t, s, u, 0, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{live, gone}}, 500)
		want := []string{blobIDA, blobIDB}
		if !reflect.DeepEqual(r.StaleBlobs, want) {
			t.Fatalf("StaleBlobs = %+v, want %+v", r.StaleBlobs, want)
		}
		// A loser (older stamp) is not stored, so it makes nothing stale; neither does a request without the kind.
		old := transcriptEntry(blobIDA, 9, stamp(base-1, "d"))
		if r := sync(t, s, u, 0, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{old}}, 500); len(r.StaleBlobs) != 0 {
			t.Errorf("loser: StaleBlobs = %+v", r.StaleBlobs)
		}
		if r := sync(t, s, u, 0, store.SyncChanges{}, 500); len(r.StaleBlobs) != 0 {
			t.Errorf("pull: StaleBlobs = %+v", r.StaleBlobs)
		}
		// The winner of a later regeneration names its id.
		newer := transcriptEntry(blobIDA, 9, stamp(base+1, "e"))
		if r := sync(t, s, u, 0, store.SyncChanges{GeneratedTranscript: []store.SyncGeneratedTranscript{newer}}, 500); !reflect.DeepEqual(r.StaleBlobs, []string{blobIDA}) {
			t.Errorf("regeneration: StaleBlobs = %+v", r.StaleBlobs)
		}
	})
	sub("folders are keyed by id, round trip their fields and never touch the other kinds", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		sync(t, s, u, 0, store.SyncChanges{Bookmark: []store.SyncBookmark{bookmarkEntry(bookmarkID, 5, "n", stamp(base, "d1"))}}, 500)
		a := folderEntry(folderID, 0, stamp(base+5, "d2"))
		b := folderEntry("11111111-2222-4333-8444-555555555555", 1<<53-1, stamp(base, "d1"))
		b.Name, b.Colour, b.Icon, b.Removed = strings.Repeat("é", 40), "violet", "comedy", true
		c := folderEntry("22222222-2222-4333-8444-555555555555", 0, stamp(base, "d1")) // same position as a: a separate item
		r := sync(t, s, u, 1, store.SyncChanges{Folder: []store.SyncFolder{a, b, c}}, 500)
		if len(r.Changes) != 3 || r.Cursor != 4 {
			t.Fatalf("cursor %d, %d changes", r.Cursor, len(r.Changes))
		}
		for i, w := range []store.SyncFolder{a, b, c} {
			if got := r.Changes[i].Folder; got == nil || *got != w || r.Changes[i].Seq != int64(i+2) {
				t.Errorf("item %d = %+v seq %d, want %+v seq %d", i, got, r.Changes[i].Seq, w, i+2)
			}
		}
		if changeID(r.Changes[0]) != "folder:"+folderID {
			t.Errorf("changeID = %s", changeID(r.Changes[0]))
		}
		if all := pull(t, s, u); len(all) != 4 || all[0].Bookmark == nil || all[0].Seq != 1 || all[0].Bookmark.PositionMS != 5 {
			t.Errorf("bookmark changed: %+v", all[0])
		}
	})

	sub("last writer wins for a folder, whole item, the tombstone included", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		put := func(pos int64, name string, removed bool, st store.SyncStamp) {
			e := folderEntry(folderID, pos, st)
			e.Name, e.Removed = name, removed
			sync(t, s, u, 0, store.SyncChanges{Folder: []store.SyncFolder{e}}, 500)
		}
		stored := func() (int64, string, bool, int64) {
			ch := pull(t, s, u)
			if len(ch) != 1 || ch[0].Folder == nil {
				t.Fatalf("changes = %+v", ch)
			}
			return ch[0].Folder.Position, ch[0].Folder.Name, ch[0].Folder.Removed, ch[0].Seq
		}
		put(1, "first", false, stamp(base, "b"))
		put(2, "old", false, stamp(base-1, "z"))
		put(3, "equal", true, stamp(base, "b"))
		put(4, "small", true, stamp(base, "A"))
		if p, n, rm, seq := stored(); p != 1 || n != "first" || rm || seq != 1 {
			t.Fatalf("losers applied: %d %s %v seq %d", p, n, rm, seq)
		}
		put(5, "second", true, stamp(base, "c"))
		if p, n, rm, seq := stored(); p != 5 || n != "second" || !rm || seq != 2 {
			t.Fatalf("greater device id: %d %s %v seq %d", p, n, rm, seq)
		}
		put(6, "third", false, stamp(base+1, "a"))
		if p, n, rm, seq := stored(); p != 6 || n != "third" || rm || seq != 3 {
			t.Fatalf("newer: %d %q %v seq %d", p, n, rm, seq)
		}
	})

	sub("a podcast folder is keyed by feed url, may name no folder and never needs the folder to exist", func(t *testing.T, s store.Store) {
		u := user(t, s, "a@example.com")
		f1, f2 := "11111111-2222-4333-8444-555555555555", "22222222-2222-4333-8444-555555555555"
		a := store.SyncPodcastFolder{FeedURL: "https://a.example/rss", FolderID: &f1, SyncStamp: stamp(base, "d")} // no folder item exists
		b := store.SyncPodcastFolder{FeedURL: "https://b.example/rss", SyncStamp: stamp(base, "d")}                // loose
		r := sync(t, s, u, 0, store.SyncChanges{PodcastFolder: []store.SyncPodcastFolder{a, b}}, 500)
		if len(r.Changes) != 2 || r.Cursor != 2 {
			t.Fatalf("%+v", r)
		}
		if g := r.Changes[0].PodcastFolder; g == nil || g.FeedURL != a.FeedURL || g.FolderID == nil || *g.FolderID != f1 || g.SyncStamp != a.SyncStamp {
			t.Errorf("a = %+v", g)
		}
		if g := r.Changes[1].PodcastFolder; g == nil || g.FeedURL != b.FeedURL || g.FolderID != nil {
			t.Errorf("b = %+v", g)
		}
		if changeID(r.Changes[0]) != "podcastfolder:https://a.example/rss" {
			t.Errorf("changeID = %s", changeID(r.Changes[0]))
		}
		// Moving a podcast rewrites only its own item; a newer null makes it loose, an older folder loses.
		moved := store.SyncPodcastFolder{FeedURL: a.FeedURL, FolderID: &f2, SyncStamp: stamp(base+1, "d")}
		loose := store.SyncPodcastFolder{FeedURL: b.FeedURL, SyncStamp: stamp(base+1, "d")}
		old := store.SyncPodcastFolder{FeedURL: b.FeedURL, FolderID: &f1, SyncStamp: stamp(base, "z")}
		r = sync(t, s, u, 2, store.SyncChanges{PodcastFolder: []store.SyncPodcastFolder{moved, loose, old}}, 500)
		if len(r.Changes) != 2 || r.Changes[0].PodcastFolder.FolderID == nil || *r.Changes[0].PodcastFolder.FolderID != f2 || r.Changes[1].PodcastFolder.FolderID != nil {
			t.Fatalf("%+v", r.Changes)
		}
		if all := pull(t, s, u); len(all) != 2 {
			t.Errorf("full pull: %d", len(all))
		}
	})

	sub("folders and podcast folders of one account are invisible to another", func(t *testing.T, s store.Store) {
		a, b := user(t, s, "a@example.com"), user(t, s, "b@example.com")
		f := folderID
		sync(t, s, a, 0, store.SyncChanges{Folder: []store.SyncFolder{folderEntry(folderID, 1, stamp(base, "d"))},
			PodcastFolder: []store.SyncPodcastFolder{{FeedURL: "https://f.example/rss", FolderID: &f, SyncStamp: stamp(base, "d")}}}, 500)
		r := sync(t, s, b, 0, store.SyncChanges{Folder: []store.SyncFolder{folderEntry(folderID, 2, stamp(base-10, "d"))}}, 500)
		if len(r.Changes) != 1 || r.Changes[0].Folder.Position != 2 || r.Cursor != 1 {
			t.Fatalf("b = %+v", r)
		}
		if got := pull(t, s, a); len(got) != 2 || got[0].Folder.Position != 1 || got[1].PodcastFolder == nil {
			t.Fatalf("a = %+v", got)
		}
	})
}
