package admin

import (
	"errors"
	"net/http"
	"regexp"
	"strings"

	"blackholecast/server/internal/store"
)

// The shares page (S6 of odd/tasks/launch-fixes.md): the maintainer takes a
// share link down by its code. The record is deleted and the code is kept as
// taken down, so the share host answers 410 Gone for it and the code is never
// issued again. Nothing is written to the log but a fixed line and the
// publisher: not the code, not what it pointed to.

// shareCode is what a code looks like (the same rule as the API and the table).
var shareCode = regexp.MustCompile(`^[a-z0-9]{8,10}$`)

type sharesPage struct {
	Email, Error, Code string
	Done               bool
}

type takedownPage struct {
	CSRF, Code, Kind, Title, Podcast string
}

func (s *server) sharesPage(w http.ResponseWriter, r *http.Request, status int, errMsg, typed string) {
	s.render(w, status, "shares", sharesPage{Email: identity(r).Email, Error: errMsg, Code: typed, Done: r.URL.Query().Get("done") == "1" && errMsg == ""})
}

func (s *server) shares(w http.ResponseWriter, r *http.Request) {
	s.sharesPage(w, r, http.StatusOK, "", "")
}

// confirmTakedown shows what the code points to (title, kind and podcast, never
// the feed URL) before anything is removed.
func (s *server) confirmTakedown(w http.ResponseWriter, r *http.Request) {
	code := strings.TrimSpace(r.URL.Query().Get("code"))
	if !shareCode.MatchString(code) {
		s.sharesPage(w, r, http.StatusUnprocessableEntity, "A share code is 8 to 10 lower-case letters and digits, like k7m2q9xwd. Nothing was changed.", "")
		return
	}
	rec, err := s.sh.GetShare(r.Context(), code)
	switch {
	case errors.Is(err, store.ErrNotFound), errors.Is(err, store.ErrShareGone):
		s.sharesPage(w, r, http.StatusUnprocessableEntity, "There is no share link with that code (or it was already taken down). Nothing was changed.", code)
	case err != nil:
		s.fail(w, "share get")
	default:
		s.render(w, http.StatusOK, "takedown", takedownPage{CSRF: s.csrfToken(identity(r)), Code: rec.Code, Kind: rec.Kind, Title: rec.Title, Podcast: rec.PodcastTitle})
	}
}

func (s *server) takeDown(w http.ResponseWriter, r *http.Request) {
	if len(r.PostForm["code"]) != 1 {
		s.sharesPage(w, r, http.StatusUnprocessableEntity, "Send the code exactly once. Nothing was changed.", "")
		return
	}
	code := strings.TrimSpace(r.PostForm.Get("code"))
	if !shareCode.MatchString(code) {
		s.sharesPage(w, r, http.StatusUnprocessableEntity, "A share code is 8 to 10 lower-case letters and digits, like k7m2q9xwd. Nothing was changed.", "")
		return
	}
	switch err := s.sh.TakeDownShare(r.Context(), code, s.now()); {
	case errors.Is(err, store.ErrNotFound):
		http.NotFound(w, r)
	case err != nil:
		s.fail(w, "share takedown")
	default:
		s.log.Info("share taken down", "publisher", identity(r).Email)
		http.Redirect(w, r, "/shares?done=1", http.StatusSeeOther)
	}
}
