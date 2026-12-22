package store

import (
	"context"
	"fmt"
	"slices"
	"strings"
	"time"
)

// MaxBuild is the largest build number accepted (a Postgres integer).
const MaxBuild = 1<<31 - 1

// AppPlatforms are the platforms the apps run on, as the apps name them in
// X-App-Platform and the announcements' platform filter.
var AppPlatforms = AnnouncementPlatforms

// BuildLimit is what the server knows about the builds of one platform.
type BuildLimit struct {
	MinBuild    int       // 0 = no minimum
	HighestSeen int       // the highest valid X-App-Build any request carried; 0 = none yet
	MinSetAt    time.Time // when the minimum was last set; zero if never
}

// MinBuildAboveSeenError is returned by SetMinBuild when the minimum would be
// above the highest build seen for the platform (the safety cap).
type MinBuildAboveSeenError struct{ HighestSeen int }

func (e *MinBuildAboveSeenError) Error() string {
	return fmt.Sprintf("store: minimum build above the highest build seen (%d)", e.HighestSeen)
}

// ValidMinBuildPlatform reports whether p is one of AppPlatforms (lower case,
// exactly).
func ValidMinBuildPlatform(p string) bool { return slices.Contains(AppPlatforms, p) }

func validBuildInput(platform string, field string, n, lowest int) error {
	if !ValidMinBuildPlatform(platform) {
		return invalid("platform", "must be one of "+strings.Join(AppPlatforms, ", "))
	}
	if n < lowest || n > MaxBuild {
		return invalid(field, fmt.Sprintf("must be between %d and %d", lowest, MaxBuild))
	}
	return nil
}

// MinBuildStore keeps the minimum app build and the highest build seen per
// platform. The server reads the limits and records the builds that ask; the
// backoffice sets the minimum. Nothing here knows who sent a build.
type MinBuildStore interface {
	// BuildLimits returns the limits of every platform that has a row. Never
	// nil.
	BuildLimits(ctx context.Context) (map[string]BuildLimit, error)
	// SetMinBuild sets the minimum of a platform (0 removes it) and MinSetAt =
	// now. It refuses with *ValidationError (unknown platform, a minimum
	// outside 0 to MaxBuild) and with *MinBuildAboveSeenError (a minimum above
	// the highest seen build; 0 is always allowed), storing nothing.
	SetMinBuild(ctx context.Context, platform string, minBuild int, now time.Time) error
	// RaiseHighestBuild records build (1 to MaxBuild) as seen for the platform
	// when it is above the stored highest, and does nothing otherwise. It never
	// changes the minimum. *ValidationError for an invalid platform or build.
	RaiseHighestBuild(ctx context.Context, platform string, build int, now time.Time) error
}
