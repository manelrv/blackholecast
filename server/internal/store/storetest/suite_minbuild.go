package storetest

import (
	"context"
	"errors"
	"testing"
	"time"

	"blackholecast/server/internal/store"
)

// RunMinBuilds executes the MinBuildStore contract against stores built by
// newStore (each subtest gets an empty one). Both the fake and Postgres must
// pass it.
func RunMinBuilds(t *testing.T, newStore func(t *testing.T) store.MinBuildStore) {
	ctx := context.Background()
	sub := func(name string, fn func(t *testing.T, s store.MinBuildStore)) {
		t.Run("minbuild/"+name, func(t *testing.T) { fn(t, newStore(t)) })
	}
	limits := func(t *testing.T, s store.MinBuildStore) map[string]store.BuildLimit {
		t.Helper()
		m, err := s.BuildLimits(ctx)
		if err != nil {
			t.Fatal(err)
		}
		if m == nil {
			t.Fatal("BuildLimits returned a nil map")
		}
		return m
	}
	raise := func(t *testing.T, s store.MinBuildStore, platform string, build int) {
		t.Helper()
		if err := s.RaiseHighestBuild(ctx, platform, build, t0); err != nil {
			t.Fatalf("raise %s %d: %v", platform, build, err)
		}
	}

	sub("an empty store has no limits", func(t *testing.T, s store.MinBuildStore) {
		if m := limits(t, s); len(m) != 0 {
			t.Errorf("limits = %+v", m)
		}
	})

	sub("the highest seen build only goes up", func(t *testing.T, s store.MinBuildStore) {
		for _, step := range []struct{ build, want int }{{20, 20}, {19, 20}, {20, 20}, {1, 20}, {25, 25}} {
			raise(t, s, "ios", step.build)
			if got := limits(t, s)["ios"].HighestSeen; got != step.want {
				t.Errorf("after build %d: highest seen = %d, want %d", step.build, got, step.want)
			}
		}
		if got := limits(t, s)["ios"].MinBuild; got != 0 {
			t.Errorf("raising the highest seen changed the minimum to %d", got)
		}
	})

	sub("platforms are independent", func(t *testing.T, s store.MinBuildStore) {
		raise(t, s, "ios", 30)
		raise(t, s, "android", 12)
		if err := s.SetMinBuild(ctx, "android", 10, t0); err != nil {
			t.Fatal(err)
		}
		m := limits(t, s)
		if m["ios"].HighestSeen != 30 || m["ios"].MinBuild != 0 || m["android"].HighestSeen != 12 || m["android"].MinBuild != 10 {
			t.Errorf("limits = %+v", m)
		}
		if _, ok := m["linux"]; ok {
			t.Errorf("a platform nobody wrote has an entry: %+v", m)
		}
	})

	sub("the minimum is set, read back and removed with 0", func(t *testing.T, s store.MinBuildStore) {
		raise(t, s, "macos", 40)
		at := t0.Add(time.Hour)
		if err := s.SetMinBuild(ctx, "macos", 35, at); err != nil {
			t.Fatal(err)
		}
		got := limits(t, s)["macos"]
		if got.MinBuild != 35 || got.HighestSeen != 40 || !got.MinSetAt.Equal(at) {
			t.Errorf("after set: %+v", got)
		}
		if err := s.SetMinBuild(ctx, "macos", 40, at.Add(time.Hour)); err != nil { // equal to the highest seen is allowed
			t.Fatalf("minimum equal to the highest seen: %v", err)
		}
		if err := s.SetMinBuild(ctx, "macos", 0, at.Add(2*time.Hour)); err != nil {
			t.Fatal(err)
		}
		got = limits(t, s)["macos"]
		if got.MinBuild != 0 || got.HighestSeen != 40 {
			t.Errorf("after removal: %+v (the highest seen must stay)", got)
		}
	})

	sub("removing a minimum that was never set is allowed", func(t *testing.T, s store.MinBuildStore) {
		if err := s.SetMinBuild(ctx, "windows", 0, t0); err != nil {
			t.Fatal(err)
		}
		if got := limits(t, s)["windows"]; got.MinBuild != 0 || got.HighestSeen != 0 || !got.MinSetAt.IsZero() {
			t.Errorf("limit = %+v", got)
		}
	})

	sub("a minimum above the highest seen build is refused and nothing changes", func(t *testing.T, s store.MinBuildStore) {
		raise(t, s, "ios", 20)
		if err := s.SetMinBuild(ctx, "ios", 15, t0); err != nil {
			t.Fatal(err)
		}
		before := limits(t, s)["ios"]
		err := s.SetMinBuild(ctx, "ios", 21, t0.Add(time.Hour))
		var above *store.MinBuildAboveSeenError
		if !errors.As(err, &above) || above.HighestSeen != 20 {
			t.Fatalf("err = %v, want *MinBuildAboveSeenError with HighestSeen 20", err)
		}
		if after := limits(t, s)["ios"]; after != before {
			t.Errorf("a refused write changed %+v to %+v", before, after)
		}
		// Nothing seen at all: any minimum is above it, and no row appears.
		err = s.SetMinBuild(ctx, "linux", 1, t0)
		if !errors.As(err, &above) || above.HighestSeen != 0 {
			t.Fatalf("err = %v, want *MinBuildAboveSeenError with HighestSeen 0", err)
		}
		if _, ok := limits(t, s)["linux"]; ok {
			t.Error("a refused write created an entry")
		}
	})

	sub("invalid input is refused with a ValidationError and nothing is stored", func(t *testing.T, s store.MinBuildStore) {
		var ve *store.ValidationError
		for name, err := range map[string]error{
			"raise unknown platform": s.RaiseHighestBuild(ctx, "web", 5, t0),
			"raise empty platform":   s.RaiseHighestBuild(ctx, "", 5, t0),
			"raise upper case":       s.RaiseHighestBuild(ctx, "IOS", 5, t0),
			"raise zero":             s.RaiseHighestBuild(ctx, "ios", 0, t0),
			"raise negative":         s.RaiseHighestBuild(ctx, "ios", -3, t0),
			"raise too large":        s.RaiseHighestBuild(ctx, "ios", store.MaxBuild+1, t0),
			"set unknown platform":   s.SetMinBuild(ctx, "web", 0, t0),
			"set negative":           s.SetMinBuild(ctx, "ios", -1, t0),
			"set too large":          s.SetMinBuild(ctx, "ios", store.MaxBuild+1, t0),
		} {
			if !errors.As(err, &ve) {
				t.Errorf("%s: err = %v, want *ValidationError", name, err)
			}
		}
		if m := limits(t, s); len(m) != 0 {
			t.Errorf("refused input stored %+v", m)
		}
	})

	sub("the largest build number is accepted", func(t *testing.T, s store.MinBuildStore) {
		raise(t, s, "android", store.MaxBuild)
		if err := s.SetMinBuild(ctx, "android", store.MaxBuild, t0); err != nil {
			t.Fatal(err)
		}
		if got := limits(t, s)["android"]; got.MinBuild != store.MaxBuild || got.HighestSeen != store.MaxBuild {
			t.Errorf("limit = %+v", got)
		}
	})
}
