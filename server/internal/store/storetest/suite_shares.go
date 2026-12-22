package storetest

import (
	"context"
	"errors"
	"math/rand/v2"
	"reflect"
	"testing"
	"time"

	"blackholecast/server/internal/store"
)

func shareOf(kind, id string) store.Share {
	s := store.Share{Code: kind[:3] + (id + "xxxxxx")[:6], Kind: kind, Title: "Title " + id, ImageURL: "https://img.example.com/" + id + ".jpg", Description: "About " + id}
	switch kind {
	case "episode":
		s.FeedURL, s.EpisodeGUID, s.PodcastTitle, s.DurationSeconds = "https://feeds.example.com/"+id+".xml", "guid-"+id, "Show "+id, 3504
	case "podcast":
		s.FeedURL, s.PodcastGUID = "https://feeds.example.com/"+id+".xml", "pguid-"+id
	case "radio":
		s.StationID = "curated:" + id
	}
	return s
}

// RunShares executes the ShareStore contract against stores built by newStore
// (each subtest gets an empty one). Both the fake and Postgres must pass it.
func RunShares(t *testing.T, newStore func(t *testing.T) store.ShareStore) {
	ctx := context.Background()
	sub := func(name string, fn func(t *testing.T, s store.ShareStore)) {
		t.Run("shares/"+name, func(t *testing.T) { fn(t, newStore(t)) })
	}

	sub("create round-trips every field", func(t *testing.T, s store.ShareStore) {
		for _, kind := range []string{"episode", "podcast", "radio"} {
			in := shareOf(kind, kind)
			got, created, err := s.UpsertShare(ctx, in, t0)
			if err != nil || !created {
				t.Fatalf("%s: created=%v err=%v", kind, created, err)
			}
			in.CreatedAt, in.UpdatedAt = t0, t0
			if !reflect.DeepEqual(got, in) {
				t.Errorf("%s upsert\n got %+v\nwant %+v", kind, got, in)
			}
			read, err := s.GetShare(ctx, in.Code)
			if err != nil || !reflect.DeepEqual(read, in) {
				t.Errorf("%s get\n got %+v (%v)\nwant %+v", kind, read, err, in)
			}
		}
	})
	sub("same identity keeps its code and refreshes the metadata", func(t *testing.T, s store.ShareStore) {
		first := shareOf("episode", "a")
		if _, _, err := s.UpsertShare(ctx, first, t0); err != nil {
			t.Fatal(err)
		}
		again := shareOf("episode", "a")
		again.Code = "otherxxxx1"
		again.Title, again.Description, again.ImageURL, again.PodcastTitle = "New", "New text", "https://img.example.com/new.png", "New show"
		got, created, err := s.UpsertShare(ctx, again, t0.Add(time.Hour))
		if err != nil || created {
			t.Fatalf("created=%v err=%v", created, err)
		}
		if got.Code != first.Code || got.Title != "New" || got.Description != "New text" || got.ImageURL != again.ImageURL ||
			got.PodcastTitle != "New show" || !got.CreatedAt.Equal(t0) || !got.UpdatedAt.Equal(t0.Add(time.Hour)) {
			t.Errorf("refreshed = %+v", got)
		}
		if _, err := s.GetShare(ctx, "otherxxxx1"); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("the unused candidate code must not exist: %v", err)
		}
	})
	sub("a refresh replaces the duration when sent and keeps it when absent", func(t *testing.T, s store.ShareStore) {
		first := shareOf("episode", "a")
		if got, _, err := s.UpsertShare(ctx, first, t0); err != nil || got.DurationSeconds != 3504 {
			t.Fatalf("first: %+v %v", got, err)
		}
		longer := first
		longer.Code, longer.DurationSeconds = "othercode1", 3600
		if got, created, err := s.UpsertShare(ctx, longer, t0.Add(time.Hour)); err != nil || created || got.DurationSeconds != 3600 {
			t.Fatalf("replaced: %+v created=%v err=%v", got, created, err)
		}
		unknown := first
		unknown.Code, unknown.DurationSeconds = "othercode2", 0
		got, created, err := s.UpsertShare(ctx, unknown, t0.Add(2*time.Hour))
		if err != nil || created || got.DurationSeconds != 3600 {
			t.Fatalf("kept: %+v created=%v err=%v", got, created, err)
		}
		if read, err := s.GetShare(ctx, first.Code); err != nil || read.DurationSeconds != 3600 {
			t.Errorf("stored: %+v %v", read, err)
		}
		none := shareOf("episode", "b")
		none.DurationSeconds = 0
		if got, _, err := s.UpsertShare(ctx, none, t0); err != nil || got.DurationSeconds != 0 {
			t.Errorf("unknown duration: %+v %v", got, err)
		}
	})
	sub("the cover tint is unset on creation, set by SetShareTint and reset when the cover changes", func(t *testing.T, s store.ShareStore) {
		first := shareOf("episode", "a")
		got, _, err := s.UpsertShare(ctx, first, t0)
		if err != nil || got.Tint != nil {
			t.Fatalf("new record: %+v %v", got.Tint, err)
		}
		for _, tint := range []int{0, 7, 11} {
			if changed, err := s.SetShareTint(ctx, first.Code, first.ImageURL, tint); err != nil || !changed {
				t.Fatalf("set %d: changed=%v %v", tint, changed, err)
			}
			read, err := s.GetShare(ctx, first.Code)
			if err != nil || read.Tint == nil || *read.Tint != tint {
				t.Fatalf("after set %d: %v %v", tint, read.Tint, err)
			}
		}
		// A refresh with the same cover keeps the tint, even with other metadata.
		same := first
		same.Code, same.Title = "othercode1", "New title"
		if got, _, err := s.UpsertShare(ctx, same, t0.Add(time.Hour)); err != nil || got.Tint == nil || *got.Tint != 11 {
			t.Fatalf("same cover: %v %v", got.Tint, err)
		}
		// Another cover: the stored tint belonged to the old one.
		other := first
		other.Code, other.ImageURL = "othercode2", "https://img.example.com/other.jpg"
		if got, _, err := s.UpsertShare(ctx, other, t0.Add(2*time.Hour)); err != nil || got.Tint != nil {
			t.Fatalf("new cover: %v %v", got.Tint, err)
		}
		if read, err := s.GetShare(ctx, first.Code); err != nil || read.Tint != nil {
			t.Errorf("stored after new cover: %v %v", read.Tint, err)
		}
	})
	sub("SetShareTint only changes the record it was computed for", func(t *testing.T, s store.ShareStore) {
		in := shareOf("podcast", "a")
		if _, _, err := s.UpsertShare(ctx, in, t0); err != nil {
			t.Fatal(err)
		}
		tintOf := func() *int {
			t.Helper()
			r, err := s.GetShare(ctx, in.Code)
			if err != nil {
				t.Fatal(err)
			}
			return r.Tint
		}
		if changed, err := s.SetShareTint(ctx, in.Code, in.ImageURL, 3); err != nil || !changed {
			t.Fatalf("first write: changed=%v %v", changed, err)
		}
		// The same bucket again is not a change.
		if changed, err := s.SetShareTint(ctx, in.Code, in.ImageURL, 3); err != nil || changed {
			t.Errorf("same bucket: changed=%v %v", changed, err)
		}
		// A bucket computed from another cover than the record has now is dropped.
		if changed, err := s.SetShareTint(ctx, in.Code, "https://img.example.com/old.jpg", 9); err != nil || changed {
			t.Errorf("stale cover: changed=%v %v", changed, err)
		}
		if got := tintOf(); got == nil || *got != 3 {
			t.Errorf("stale write changed the tint: %v", got)
		}
		// An unknown code changes nothing.
		if changed, err := s.SetShareTint(ctx, "nosuchcode", in.ImageURL, 3); err != nil || changed {
			t.Errorf("unknown code: changed=%v %v", changed, err)
		}
		// A refresh that replaced the cover, then the old fetch finishing: still unset.
		moved := in
		moved.Code, moved.ImageURL = "othercode3", "https://img.example.com/new.jpg"
		if _, _, err := s.UpsertShare(ctx, moved, t0.Add(time.Hour)); err != nil {
			t.Fatal(err)
		}
		if changed, err := s.SetShareTint(ctx, in.Code, in.ImageURL, 5); err != nil || changed {
			t.Errorf("old cover after refresh: changed=%v %v", changed, err)
		}
		if got := tintOf(); got != nil {
			t.Errorf("the old cover's bucket reached the new record: %d", *got)
		}
		for _, bad := range []int{-1, 12} {
			if _, err := s.SetShareTint(ctx, in.Code, moved.ImageURL, bad); err == nil {
				t.Errorf("tint %d accepted", bad)
			}
		}
		if got := tintOf(); got != nil {
			t.Errorf("a refused tint was stored: %d", *got)
		}
	})
	sub("identity is the kind plus what names the item", func(t *testing.T, s store.ShareStore) {
		ep := shareOf("episode", "a")
		pod := shareOf("podcast", "a") // same feed URL as the episode, other kind
		pod.FeedURL = ep.FeedURL
		ep2 := ep
		ep2.Code, ep2.EpisodeGUID = "differenta", "guid-other"
		for _, x := range []store.Share{ep, pod, ep2} {
			if _, created, err := s.UpsertShare(ctx, x, t0); err != nil || !created {
				t.Fatalf("%s %s: created=%v err=%v", x.Kind, x.Code, created, err)
			}
		}
	})
	sub("a podcast guid is metadata, not identity", func(t *testing.T, s store.ShareStore) {
		a := shareOf("podcast", "a")
		a.PodcastGUID = ""
		if _, _, err := s.UpsertShare(ctx, a, t0); err != nil {
			t.Fatal(err)
		}
		b := a
		b.Code, b.PodcastGUID = "anotherco1", "now-known"
		got, created, err := s.UpsertShare(ctx, b, t0)
		if err != nil || created || got.Code != a.Code || got.PodcastGUID != "now-known" {
			t.Errorf("got %+v created=%v err=%v", got, created, err)
		}
	})
	sub("a code taken by another item is reported", func(t *testing.T, s store.ShareStore) {
		a := shareOf("episode", "a")
		if _, _, err := s.UpsertShare(ctx, a, t0); err != nil {
			t.Fatal(err)
		}
		b := shareOf("episode", "b")
		b.Code = a.Code
		if _, _, err := s.UpsertShare(ctx, b, t0); !errors.Is(err, store.ErrCodeTaken) {
			t.Fatalf("err = %v, want ErrCodeTaken", err)
		}
		b.Code = "freshcode9"
		if _, created, err := s.UpsertShare(ctx, b, t0); err != nil || !created {
			t.Errorf("retry with a new code: created=%v err=%v", created, err)
		}
	})
	sub("an item at the length limits, hard to compress, can be stored and found again", func(t *testing.T, s store.ShareStore) {
		rnd := rand.New(rand.NewPCG(1, 2))
		noise := func(n int) string {
			const alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
			b := make([]byte, n)
			for i := range b {
				b[i] = alphabet[rnd.IntN(len(alphabet))]
			}
			return string(b)
		}
		const prefix = "https://f.example.com/"
		in := store.Share{Code: "maxlength9", Kind: "episode", FeedURL: prefix + noise(2048-len(prefix)), EpisodeGUID: noise(1024), Title: "T"}
		first, created, err := s.UpsertShare(ctx, in, t0)
		if err != nil || !created {
			t.Fatalf("created=%v err=%v", created, err)
		}
		in.Code, in.Title = "maxlength8", "Again"
		again, created, err := s.UpsertShare(ctx, in, t0.Add(time.Hour))
		if err != nil || created || again.Code != first.Code || again.Title != "Again" {
			t.Errorf("repeat: %+v created=%v err=%v", again, created, err)
		}
	})
	sub("takedown removes the record, tombstones the code and frees the identity", func(t *testing.T, s store.ShareStore) {
		a, other := shareOf("episode", "a"), shareOf("podcast", "b")
		for _, x := range []store.Share{a, other} {
			if _, _, err := s.UpsertShare(ctx, x, t0); err != nil {
				t.Fatal(err)
			}
		}
		if err := s.TakeDownShare(ctx, a.Code, t0.Add(time.Hour)); err != nil {
			t.Fatalf("take down: %v", err)
		}
		if _, err := s.GetShare(ctx, a.Code); !errors.Is(err, store.ErrShareGone) {
			t.Errorf("get after takedown: %v, want ErrShareGone", err)
		}
		if n, err := s.CountShares(ctx); err != nil || n != 1 {
			t.Errorf("count = %d, %v, want 1", n, err)
		}
		if got, err := s.ListSharesCreatedSince(ctx, t0, 5); err != nil || len(got) != 1 || got[0].Code != other.Code {
			t.Errorf("list = %+v, %v", got, err)
		}
		if got, err := s.GetShare(ctx, other.Code); err != nil || got.Code != other.Code {
			t.Errorf("another record must stay: %+v, %v", got, err)
		}
		if changed, err := s.SetShareTint(ctx, a.Code, a.ImageURL, 3); err != nil || changed {
			t.Errorf("tint of a taken-down code: changed=%v err=%v", changed, err)
		}
		// The code is never issued again, not even to a new item.
		b := shareOf("episode", "c")
		b.Code = a.Code
		if _, _, err := s.UpsertShare(ctx, b, t0.Add(2*time.Hour)); !errors.Is(err, store.ErrCodeTaken) {
			t.Errorf("reuse of a taken-down code: %v, want ErrCodeTaken", err)
		}
		if _, err := s.GetShare(ctx, a.Code); !errors.Is(err, store.ErrShareGone) {
			t.Errorf("the refused reuse stored something: %v", err)
		}
		// The same item shared again gets a new code.
		again := shareOf("episode", "a")
		again.Code = "newcodexx1"
		got, created, err := s.UpsertShare(ctx, again, t0.Add(2*time.Hour))
		if err != nil || !created || got.Code != "newcodexx1" {
			t.Fatalf("re-share: %+v created=%v err=%v", got, created, err)
		}
		// A refresh of a live record is not blocked by a candidate code that was taken down.
		refresh := shareOf("episode", "a")
		refresh.Code = a.Code
		if got, created, err := s.UpsertShare(ctx, refresh, t0.Add(3*time.Hour)); err != nil || created || got.Code != "newcodexx1" {
			t.Errorf("refresh with a tombstoned candidate: %+v created=%v err=%v", got, created, err)
		}
	})
	sub("takedown of an unknown or already taken-down code is not found and writes nothing", func(t *testing.T, s store.ShareStore) {
		if err := s.TakeDownShare(ctx, "neverseen9", t0); !errors.Is(err, store.ErrNotFound) {
			t.Fatalf("unknown code: %v, want ErrNotFound", err)
		}
		if _, err := s.GetShare(ctx, "neverseen9"); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("a refused takedown left a tombstone: %v", err)
		}
		x := store.Share{Code: "neverseen9", Kind: "radio", StationID: "curated:x", Title: "X"}
		if _, created, err := s.UpsertShare(ctx, x, t0); err != nil || !created {
			t.Errorf("the code must still be usable: created=%v err=%v", created, err)
		}
		if err := s.TakeDownShare(ctx, "neverseen9", t0); err != nil {
			t.Fatal(err)
		}
		if err := s.TakeDownShare(ctx, "neverseen9", t0.Add(time.Hour)); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("second takedown: %v, want ErrNotFound", err)
		}
		if _, err := s.GetShare(ctx, "neverseen9"); !errors.Is(err, store.ErrShareGone) {
			t.Errorf("still gone: %v", err)
		}
	})
	sub("unknown code", func(t *testing.T, s store.ShareStore) {
		if _, err := s.GetShare(ctx, "nosuchcode"); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("err = %v, want ErrNotFound", err)
		}
	})
	sub("count is the number of stored records, repeats included once", func(t *testing.T, s store.ShareStore) {
		if n, err := s.CountShares(ctx); err != nil || n != 0 {
			t.Fatalf("empty: n=%d err=%v", n, err)
		}
		for _, in := range []store.Share{shareOf("episode", "a"), shareOf("podcast", "b"), shareOf("radio", "c")} {
			if _, _, err := s.UpsertShare(ctx, in, t0); err != nil {
				t.Fatal(err)
			}
		}
		if _, created, err := s.UpsertShare(ctx, shareOf("episode", "a"), t0.Add(time.Hour)); err != nil || created {
			t.Fatalf("repeat: created=%v err=%v", created, err)
		}
		if n, err := s.CountShares(ctx); err != nil || n != 3 {
			t.Errorf("n=%d err=%v, want 3", n, err)
		}
	})
	sub("list created since: newest first, limited, by creation not refresh", func(t *testing.T, s store.ShareStore) {
		if got, err := s.ListSharesCreatedSince(ctx, t0, 5); err != nil || len(got) != 0 {
			t.Fatalf("empty: %v, %v", got, err)
		}
		old, mid, newest := shareOf("episode", "old"), shareOf("podcast", "mid"), shareOf("radio", "new")
		for i, x := range []store.Share{old, mid, newest} {
			if _, _, err := s.UpsertShare(ctx, x, t0.Add(time.Duration(i)*time.Hour)); err != nil {
				t.Fatal(err)
			}
		}
		// A refresh moves updated_at only: the item is still the old one.
		if _, _, err := s.UpsertShare(ctx, old, t0.Add(5*time.Hour)); err != nil {
			t.Fatal(err)
		}
		got, err := s.ListSharesCreatedSince(ctx, t0.Add(time.Hour), 5)
		if err != nil || len(got) != 2 || got[0].Code != newest.Code || got[1].Code != mid.Code {
			t.Fatalf("since t0+1h = %+v, %v", got, err)
		}
		if got[0].Kind != "radio" || got[0].Title != newest.Title || !got[0].CreatedAt.Equal(t0.Add(2*time.Hour)) {
			t.Errorf("fields = %+v", got[0])
		}
		if ep, _ := s.ListSharesCreatedSince(ctx, t0, 5); len(ep) != 3 || ep[2].PodcastTitle != old.PodcastTitle {
			t.Errorf("all = %+v", ep)
		}
		if got, _ := s.ListSharesCreatedSince(ctx, t0, 1); len(got) != 1 || got[0].Code != newest.Code {
			t.Errorf("limit 1 = %+v", got)
		}
		if got, _ := s.ListSharesCreatedSince(ctx, t0.Add(3*time.Hour), 5); len(got) != 0 {
			t.Errorf("after all = %+v", got)
		}
		if got, _ := s.ListSharesCreatedSince(ctx, t0, 0); len(got) != 0 {
			t.Errorf("limit 0 = %+v", got)
		}
	})

	// ---- the global daily cap (S5 of odd/tasks/launch-fixes.md) ----

	day := time.Date(2026, 12, 22, 0, 0, 0, 0, time.UTC)
	sub("the daily cap defaults to 1000 and is validated when set", func(t *testing.T, s store.ShareStore) {
		if n, err := s.ShareDailyCap(ctx); err != nil || n != 1000 {
			t.Fatalf("default = %d, %v", n, err)
		}
		for _, bad := range []int{0, -1, 100001, 1 << 40} {
			err := s.SetShareDailyCap(ctx, bad, t0)
			var ve *store.ValidationError
			if !errors.As(err, &ve) || ve.Field != "dailyCap" {
				t.Errorf("cap %d: %v, want a *ValidationError on dailyCap", bad, err)
			}
			if n, _ := s.ShareDailyCap(ctx); n != 1000 {
				t.Errorf("cap %d refused but the stored cap is %d", bad, n)
			}
		}
		for _, ok := range []int{1, 100000, 250} {
			if err := s.SetShareDailyCap(ctx, ok, t0); err != nil {
				t.Fatalf("cap %d: %v", ok, err)
			}
			if n, err := s.ShareDailyCap(ctx); err != nil || n != ok {
				t.Errorf("cap %d read back as %d, %v", ok, n, err)
			}
		}
	})
	sub("a capped upsert refuses a new record at the cap and stores nothing", func(t *testing.T, s store.ShareStore) {
		if err := s.SetShareDailyCap(ctx, 2, t0); err != nil {
			t.Fatal(err)
		}
		now := day.Add(10 * time.Hour)
		for _, id := range []string{"a", "b"} {
			if _, created, err := s.UpsertShareCapped(ctx, shareOf("episode", id), now); err != nil || !created {
				t.Fatalf("%s under the cap: created=%v err=%v", id, created, err)
			}
		}
		third := shareOf("episode", "c")
		got, created, err := s.UpsertShareCapped(ctx, third, now)
		if !errors.Is(err, store.ErrShareCapReached) || created || !reflect.DeepEqual(got, store.Share{}) {
			t.Fatalf("at the cap: %+v created=%v err=%v", got, created, err)
		}
		if _, err := s.GetShare(ctx, third.Code); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("a refused record exists: %v", err)
		}
		if n, _ := s.CountShares(ctx); n != 2 {
			t.Errorf("stored = %d, want 2", n)
		}
		if n, _ := s.CountSharesCreatedSince(ctx, day); n != 2 {
			t.Errorf("created today = %d, want 2", n)
		}
	})
	sub("an item that already has a code is served at the cap and refreshed", func(t *testing.T, s store.ShareStore) {
		if err := s.SetShareDailyCap(ctx, 1, t0); err != nil {
			t.Fatal(err)
		}
		now := day.Add(10 * time.Hour)
		first, _, err := s.UpsertShareCapped(ctx, shareOf("episode", "a"), now)
		if err != nil {
			t.Fatal(err)
		}
		again := shareOf("episode", "a")
		again.Code, again.Title = "otherxxxx1", "Renamed"
		got, created, err := s.UpsertShareCapped(ctx, again, now.Add(time.Minute))
		if err != nil || created || got.Code != first.Code || got.Title != "Renamed" {
			t.Fatalf("existing at the cap: %+v created=%v err=%v", got, created, err)
		}
		if _, _, err := s.UpsertShareCapped(ctx, shareOf("podcast", "b"), now); !errors.Is(err, store.ErrShareCapReached) {
			t.Errorf("a new item at the cap: %v", err)
		}
	})
	sub("the cap counts records created since UTC midnight only", func(t *testing.T, s store.ShareStore) {
		if err := s.SetShareDailyCap(ctx, 1, t0); err != nil {
			t.Fatal(err)
		}
		late := day.Add(24*time.Hour - time.Second)
		if _, _, err := s.UpsertShareCapped(ctx, shareOf("episode", "a"), late); err != nil {
			t.Fatal(err)
		}
		if _, _, err := s.UpsertShareCapped(ctx, shareOf("episode", "b"), late); !errors.Is(err, store.ErrShareCapReached) {
			t.Errorf("same day: %v", err)
		}
		if _, created, err := s.UpsertShareCapped(ctx, shareOf("episode", "b"), day.Add(24*time.Hour)); err != nil || !created {
			t.Errorf("at the next UTC midnight: created=%v err=%v", created, err)
		}
		if n, _ := s.CountSharesCreatedSince(ctx, day.Add(24*time.Hour)); n != 1 {
			t.Errorf("created since the next midnight = %d, want 1", n)
		}
	})
	sub("a changed cap applies to the next request", func(t *testing.T, s store.ShareStore) {
		now := day.Add(time.Hour)
		if err := s.SetShareDailyCap(ctx, 1, now); err != nil {
			t.Fatal(err)
		}
		if _, _, err := s.UpsertShareCapped(ctx, shareOf("episode", "a"), now); err != nil {
			t.Fatal(err)
		}
		if _, _, err := s.UpsertShareCapped(ctx, shareOf("episode", "b"), now); !errors.Is(err, store.ErrShareCapReached) {
			t.Fatalf("at 1: %v", err)
		}
		if err := s.SetShareDailyCap(ctx, 2, now); err != nil {
			t.Fatal(err)
		}
		if _, created, err := s.UpsertShareCapped(ctx, shareOf("episode", "b"), now); err != nil || !created {
			t.Errorf("after raising to 2: created=%v err=%v", created, err)
		}
		if err := s.SetShareDailyCap(ctx, 1, now); err != nil { // below today's count: nothing is deleted
			t.Fatal(err)
		}
		if n, _ := s.CountShares(ctx); n != 2 {
			t.Errorf("lowering the cap removed records: %d left", n)
		}
		if _, _, err := s.UpsertShareCapped(ctx, shareOf("episode", "c"), now); !errors.Is(err, store.ErrShareCapReached) {
			t.Errorf("below the count: %v", err)
		}
	})
	sub("a capped upsert keeps the taken-down code rule", func(t *testing.T, s store.ShareStore) {
		now := day.Add(time.Hour)
		gone := shareOf("episode", "a")
		if _, _, err := s.UpsertShareCapped(ctx, gone, now); err != nil {
			t.Fatal(err)
		}
		if err := s.TakeDownShare(ctx, gone.Code, now); err != nil {
			t.Fatal(err)
		}
		reuse := shareOf("episode", "b")
		reuse.Code = gone.Code
		if _, _, err := s.UpsertShareCapped(ctx, reuse, now); !errors.Is(err, store.ErrCodeTaken) {
			t.Errorf("taken-down code below the cap: %v, want ErrCodeTaken", err)
		}
		// A takedown frees its slot: the record is gone.
		if err := s.SetShareDailyCap(ctx, 1, now); err != nil {
			t.Fatal(err)
		}
		if _, created, err := s.UpsertShareCapped(ctx, shareOf("episode", "c"), now); err != nil || !created {
			t.Errorf("after a takedown: created=%v err=%v", created, err)
		}
	})
	sub("an uncapped upsert ignores the cap", func(t *testing.T, s store.ShareStore) {
		if err := s.SetShareDailyCap(ctx, 1, t0); err != nil {
			t.Fatal(err)
		}
		for _, id := range []string{"a", "b", "c"} {
			if _, created, err := s.UpsertShare(ctx, shareOf("episode", id), t0); err != nil || !created {
				t.Fatalf("%s: created=%v err=%v", id, created, err)
			}
		}
	})
	sub("the cap alert of a UTC day is claimed once", func(t *testing.T, s store.ShareStore) {
		claim := func(d time.Time) bool {
			t.Helper()
			ok, err := s.ClaimShareCapAlert(ctx, d)
			if err != nil {
				t.Fatal(err)
			}
			return ok
		}
		if !claim(day) {
			t.Fatal("the first claim of a day failed")
		}
		if claim(day) {
			t.Error("the same day was claimed twice")
		}
		if claim(day.Add(-24 * time.Hour)) {
			t.Error("an earlier day was claimed after a later one")
		}
		if !claim(day.Add(24 * time.Hour)) {
			t.Error("the next day could not be claimed")
		}
		if n, err := s.ShareDailyCap(ctx); err != nil || n != 1000 {
			t.Errorf("claiming changed the cap: %d, %v", n, err)
		}
		if err := s.SetShareDailyCap(ctx, 7, t0); err != nil {
			t.Fatal(err)
		}
		if claim(day.Add(24 * time.Hour)) {
			t.Error("setting the cap reset the claim")
		}
	})
}
