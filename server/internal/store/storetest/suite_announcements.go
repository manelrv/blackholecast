package storetest

import (
	"context"
	"errors"
	"reflect"
	"strings"
	"testing"
	"time"

	"blackholecast/server/internal/store"
)

func ptr[T any](v T) *T { return &v }

func ann(id string) store.Announcement {
	return store.Announcement{
		ID: id, Kind: "info", StartsAt: t0, EndsAt: t0.Add(2 * time.Hour),
		Texts:     store.Texts{EN: store.Text{Title: "Title " + id, Body: "Body " + id}},
		Platforms: []string{}, Languages: []string{}, // the stores return empty lists, not nil
	}
}

func ids(list []store.Announcement) []string {
	out := []string{}
	for _, a := range list {
		out = append(out, a.ID)
	}
	return out
}

// RunAnnouncements executes the AnnouncementStore contract against stores
// built by newStore (each subtest gets an empty one). Both the fake and
// Postgres must pass it.
func RunAnnouncements(t *testing.T, newStore func(t *testing.T) store.AnnouncementStore) {
	ctx := context.Background()
	sub := func(name string, fn func(t *testing.T, s store.AnnouncementStore)) {
		t.Run("announcements/"+name, func(t *testing.T) { fn(t, newStore(t)) })
	}
	create := func(t *testing.T, s store.AnnouncementStore, a store.Announcement) {
		t.Helper()
		if err := s.CreateAnnouncement(ctx, a, t0); err != nil {
			t.Fatalf("create %s: %v", a.ID, err)
		}
	}
	current := func(t *testing.T, s store.AnnouncementStore, now time.Time, q store.AnnouncementQuery) []string {
		t.Helper()
		list, err := s.ListCurrentAnnouncements(ctx, now, q)
		if err != nil {
			t.Fatal(err)
		}
		return ids(list)
	}

	sub("create and get round-trip every field", func(t *testing.T, s store.AnnouncementStore) {
		a := ann("full-1")
		a.Kind, a.Critical = "outage", true
		a.Texts.ES = &store.Text{Title: "Título", Body: "Cuerpo"}
		a.Texts.CA = &store.Text{Title: "Títol", Body: "Cos"}
		a.Link = ptr("https://status.example.com/incident")
		a.Platforms = []string{"ios", "android"}
		a.MinBuild, a.MaxBuild = ptr(18), ptr(30)
		a.Languages = []string{"en", "es"}
		create(t, s, a)
		got, err := s.GetAnnouncement(ctx, "full-1")
		if err != nil {
			t.Fatal(err)
		}
		a.CreatedAt, a.UpdatedAt = t0, t0
		if !reflect.DeepEqual(got, a) {
			t.Errorf("got %+v\nwant %+v", got, a)
		}
	})
	sub("optional fields come back empty", func(t *testing.T, s store.AnnouncementStore) {
		create(t, s, ann("bare"))
		got, err := s.GetAnnouncement(ctx, "bare")
		if err != nil {
			t.Fatal(err)
		}
		if got.Link != nil || got.MinBuild != nil || got.MaxBuild != nil || got.Texts.ES != nil || got.Texts.CA != nil ||
			got.Platforms == nil || len(got.Platforms) != 0 || got.Languages == nil || len(got.Languages) != 0 {
			t.Errorf("optional fields not empty: %+v", got)
		}
	})
	sub("get unknown is ErrNotFound", func(t *testing.T, s store.AnnouncementStore) {
		if _, err := s.GetAnnouncement(ctx, "nope"); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("err = %v", err)
		}
	})
	sub("create duplicate id is ErrAlreadyExists and keeps the first", func(t *testing.T, s store.AnnouncementStore) {
		create(t, s, ann("dup"))
		b := ann("dup")
		b.Texts.EN.Title = "Other"
		if err := s.CreateAnnouncement(ctx, b, t0); !errors.Is(err, store.ErrAlreadyExists) {
			t.Fatalf("err = %v", err)
		}
		if got, _ := s.GetAnnouncement(ctx, "dup"); got.Texts.EN.Title != "Title dup" {
			t.Errorf("first announcement changed: %+v", got)
		}
	})
	sub("create invalid is a ValidationError and stores nothing", func(t *testing.T, s store.AnnouncementStore) {
		a := ann("Bad Id")
		err := s.CreateAnnouncement(ctx, a, t0)
		var ve *store.ValidationError
		if !errors.As(err, &ve) || ve.Field != "id" {
			t.Fatalf("err = %v", err)
		}
		if all, _ := s.ListAnnouncements(ctx); len(all) != 0 {
			t.Errorf("stored %v", ids(all))
		}
	})
	sub("update replaces the fields, keeps created_at and sets updated_at", func(t *testing.T, s store.AnnouncementStore) {
		create(t, s, ann("up"))
		a := ann("up")
		a.Kind, a.Critical = "feature", true
		a.Texts.EN.Title = "New title"
		a.Platforms = []string{"macos"}
		a.EndsAt = t0.Add(5 * time.Hour)
		later := t0.Add(time.Hour)
		if err := s.UpdateAnnouncement(ctx, a, later); err != nil {
			t.Fatal(err)
		}
		got, _ := s.GetAnnouncement(ctx, "up")
		a.CreatedAt, a.UpdatedAt = t0, later
		if !reflect.DeepEqual(got, a) {
			t.Errorf("got %+v\nwant %+v", got, a)
		}
	})
	sub("update unknown is ErrNotFound", func(t *testing.T, s store.AnnouncementStore) {
		if err := s.UpdateAnnouncement(ctx, ann("ghost"), t0); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("err = %v", err)
		}
	})
	sub("update invalid leaves the stored one unchanged", func(t *testing.T, s store.AnnouncementStore) {
		create(t, s, ann("keep"))
		a := ann("keep")
		a.EndsAt = a.StartsAt
		var ve *store.ValidationError
		if err := s.UpdateAnnouncement(ctx, a, t0.Add(time.Hour)); !errors.As(err, &ve) || ve.Field != "endsAt" {
			t.Fatalf("err = %v", err)
		}
		got, _ := s.GetAnnouncement(ctx, "keep")
		want := ann("keep")
		want.CreatedAt, want.UpdatedAt = t0, t0
		if !reflect.DeepEqual(got, want) {
			t.Errorf("changed: %+v", got)
		}
	})
	sub("delete removes it; unknown is ErrNotFound", func(t *testing.T, s store.AnnouncementStore) {
		create(t, s, ann("gone"))
		if err := s.DeleteAnnouncement(ctx, "gone"); err != nil {
			t.Fatal(err)
		}
		if _, err := s.GetAnnouncement(ctx, "gone"); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("get after delete: %v", err)
		}
		if err := s.DeleteAnnouncement(ctx, "gone"); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("second delete: %v", err)
		}
	})
	sub("list all is newest start first, then id, and never nil", func(t *testing.T, s store.AnnouncementStore) {
		empty, err := s.ListAnnouncements(ctx)
		if err != nil || empty == nil || len(empty) != 0 {
			t.Fatalf("empty list = %#v, %v", empty, err)
		}
		old, newer, tieB, tieA := ann("old"), ann("newer"), ann("tie-b"), ann("tie-a")
		old.StartsAt, old.EndsAt = t0.Add(-48*time.Hour), t0.Add(-24*time.Hour) // past ones are listed too
		newer.StartsAt, newer.EndsAt = t0.Add(10*time.Hour), t0.Add(11*time.Hour)
		for _, a := range []store.Announcement{old, tieB, newer, tieA} {
			create(t, s, a)
		}
		all, _ := s.ListAnnouncements(ctx)
		if got, want := ids(all), []string{"newer", "tie-a", "tie-b", "old"}; !reflect.DeepEqual(got, want) {
			t.Errorf("order = %v, want %v", got, want)
		}
	})

	sub("current: the window is starts_at <= now < ends_at", func(t *testing.T, s store.AnnouncementStore) {
		create(t, s, ann("w")) // t0 .. t0+2h
		q := store.AnnouncementQuery{}
		for _, c := range []struct {
			name string
			now  time.Time
			want bool
		}{
			{"one second before the start", t0.Add(-time.Second), false},
			{"at the start", t0, true},
			{"inside", t0.Add(time.Hour), true},
			{"one second before the end", t0.Add(2*time.Hour - time.Second), true},
			{"at the end", t0.Add(2 * time.Hour), false},
			{"after the end", t0.Add(3 * time.Hour), false},
		} {
			if got := len(current(t, s, c.now, q)) == 1; got != c.want {
				t.Errorf("%s: shown = %v, want %v", c.name, got, c.want)
			}
		}
	})
	sub("current: platform filter, empty means all", func(t *testing.T, s store.AnnouncementStore) {
		all, ios, mobile := ann("all"), ann("ios"), ann("mobile")
		ios.Platforms = []string{"ios"}
		mobile.Platforms = []string{"ios", "android"}
		for _, a := range []store.Announcement{all, ios, mobile} {
			create(t, s, a)
		}
		for platform, want := range map[string][]string{
			"ios":     {"all", "ios", "mobile"},
			"android": {"all", "mobile"},
			"macos":   {"all"},
			"":        {"all"}, // unknown platform: only the unrestricted ones
		} {
			got := current(t, s, t0, store.AnnouncementQuery{Platform: platform})
			if !sameSet(got, want) {
				t.Errorf("platform %q: %v, want %v", platform, got, want)
			}
		}
	})
	sub("current: build range is inclusive and open-ended", func(t *testing.T, s store.AnnouncementStore) {
		free, from, upTo, between := ann("free"), ann("from"), ann("upto"), ann("between")
		from.MinBuild = ptr(20)
		upTo.MaxBuild = ptr(30)
		between.MinBuild, between.MaxBuild = ptr(20), ptr(30)
		for _, a := range []store.Announcement{free, from, upTo, between} {
			create(t, s, a)
		}
		for build, want := range map[int][]string{
			0:  {"free"}, // unknown build: only the unrestricted ones
			19: {"free", "upto"},
			20: {"free", "from", "upto", "between"},
			30: {"free", "from", "upto", "between"},
			31: {"free", "from"},
		} {
			got := current(t, s, t0, store.AnnouncementQuery{Build: build})
			if !sameSet(got, want) {
				t.Errorf("build %d: %v, want %v", build, got, want)
			}
		}
	})
	sub("current: language filter, empty means all", func(t *testing.T, s store.AnnouncementStore) {
		all, ca, esca := ann("all"), ann("ca"), ann("esca")
		ca.Languages = []string{"ca"}
		esca.Languages = []string{"es", "ca"}
		for _, a := range []store.Announcement{all, ca, esca} {
			create(t, s, a)
		}
		for lang, want := range map[string][]string{
			"ca": {"all", "ca", "esca"},
			"es": {"all", "esca"},
			"en": {"all"},
			"":   {"all"},
		} {
			got := current(t, s, t0, store.AnnouncementQuery{Lang: lang})
			if !sameSet(got, want) {
				t.Errorf("lang %q: %v, want %v", lang, got, want)
			}
		}
	})
	sub("current: critical first, then newest start, then id", func(t *testing.T, s store.AnnouncementStore) {
		a, b, c, d := ann("a"), ann("b"), ann("c"), ann("d")
		a.StartsAt = t0.Add(-3 * time.Hour)
		b.StartsAt = t0.Add(-1 * time.Hour)
		c.StartsAt, c.Critical = t0.Add(-2*time.Hour), true
		d.StartsAt = t0.Add(-1 * time.Hour)
		for _, x := range []store.Announcement{a, b, c, d} {
			create(t, s, x)
		}
		got := current(t, s, t0, store.AnnouncementQuery{})
		if want := []string{"c", "b", "d", "a"}; !reflect.DeepEqual(got, want) {
			t.Errorf("order = %v, want %v", got, want)
		}
	})
	sub("current: nothing is a non-nil empty list", func(t *testing.T, s store.AnnouncementStore) {
		list, err := s.ListCurrentAnnouncements(ctx, t0, store.AnnouncementQuery{})
		if err != nil || list == nil || len(list) != 0 {
			t.Errorf("list = %#v, %v", list, err)
		}
	})
	sub("id of 64 characters is accepted, 65 is not", func(t *testing.T, s store.AnnouncementStore) {
		create(t, s, ann(strings.Repeat("a", 64)))
		if err := s.CreateAnnouncement(ctx, ann(strings.Repeat("a", 65)), t0); err == nil {
			t.Error("65 characters accepted")
		}
	})
}

func sameSet(got, want []string) bool {
	if len(got) != len(want) {
		return false
	}
	m := map[string]bool{}
	for _, g := range got {
		m[g] = true
	}
	for _, w := range want {
		if !m[w] {
			return false
		}
	}
	return true
}
