package admin

import (
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"

	"blackholecast/server/internal/store"
)

// The minimum app build page (T9 of odd/tasks/launch-fixes.md): per platform,
// the lowest build the API still serves, and the highest build seen, which caps
// what can be set.

type minRow struct {
	Platform, Minimum, Seen, Value string
}

type minPage struct {
	CSRF, Email, Error string
	Rows               []minRow
}

func (s *server) minBuildPage(w http.ResponseWriter, r *http.Request, status int, errMsg, errPlatform, typed string) {
	limits, err := s.mb.BuildLimits(r.Context())
	if err != nil {
		s.fail(w, "min build list")
		return
	}
	p := minPage{CSRF: s.csrfToken(identity(r)), Email: identity(r).Email, Error: errMsg}
	for _, platform := range store.AppPlatforms {
		l := limits[platform]
		row := minRow{Platform: platform, Minimum: "None", Seen: "Not seen yet", Value: strconv.Itoa(l.MinBuild)}
		if l.MinBuild > 0 {
			row.Minimum = strconv.Itoa(l.MinBuild)
		}
		if l.HighestSeen > 0 {
			row.Seen = strconv.Itoa(l.HighestSeen)
		}
		if platform == errPlatform {
			row.Value = typed
		}
		p.Rows = append(p.Rows, row)
	}
	s.render(w, status, "minbuild", p)
}

func (s *server) minBuild(w http.ResponseWriter, r *http.Request) {
	s.minBuildPage(w, r, http.StatusOK, "", "", "")
}

func (s *server) setMinBuild(w http.ResponseWriter, r *http.Request) {
	platform, typed := strings.TrimSpace(r.PostForm.Get("platform")), strings.TrimSpace(r.PostForm.Get("min_build"))
	refuse := func(msg string) { s.minBuildPage(w, r, http.StatusUnprocessableEntity, msg, platform, typed) }
	if len(r.PostForm["platform"]) > 1 || len(r.PostForm["min_build"]) > 1 {
		platform, typed = "", ""
		refuse("Send the platform and the minimum build at most once each. Nothing was changed.")
		return
	}
	if !store.ValidMinBuildPlatform(platform) {
		refuse("The platform must be one of " + strings.Join(store.AppPlatforms, ", ") + ". Nothing was changed.")
		return
	}
	n, ok := parseBuild(typed)
	if !ok {
		refuse(fmt.Sprintf("The minimum build for %s must be a whole number from 0 to %d (0 removes the minimum). Nothing was changed.", platform, store.MaxBuild))
		return
	}
	limits, err := s.mb.BuildLimits(r.Context())
	if err != nil {
		s.fail(w, "min build read")
		return
	}
	old := limits[platform].MinBuild
	err = s.mb.SetMinBuild(r.Context(), platform, n, s.now())
	var above *store.MinBuildAboveSeenError
	switch {
	case errors.As(err, &above):
		refuse(fmt.Sprintf("The minimum build for %s cannot be %d: the highest build seen for it is %d, and a higher minimum would lock out every user. "+
			"The number is the highest X-App-Build the server received, so wait until the new build has asked the server (open it once). Nothing was changed.", platform, n, above.HighestSeen))
	case err != nil:
		var ve *store.ValidationError
		if errors.As(err, &ve) {
			refuse("The minimum build " + ve.Reason + ". Nothing was changed.")
			return
		}
		s.fail(w, "min build set")
	default:
		// A fixed message with the values only: no address, no free text.
		s.log.Info("minimum build changed", "platform", platform, "old", old, "new", n)
		s.invalidateMin()
		http.Redirect(w, r, "/min-build", http.StatusSeeOther)
	}
}

// parseBuild reads a non-negative whole number of ASCII digits that fits a
// Postgres integer.
func parseBuild(v string) (int, bool) {
	if v == "" || len(v) > 10 {
		return 0, false
	}
	for _, c := range v {
		if c < '0' || c > '9' {
			return 0, false
		}
	}
	n, err := strconv.Atoi(v)
	return n, err == nil && n <= store.MaxBuild
}
