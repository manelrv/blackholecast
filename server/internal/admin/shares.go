package admin

import (
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"strconv"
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
	// The daily cap on new share links (S5 of odd/tasks/launch-fixes.md):
	// what was created since UTC midnight, the stored cap (or what was typed
	// when a change was refused) and the CSRF proof of the cap form.
	CSRF       string
	Today, Cap int
	CapTyped   string
}

type takedownPage struct {
	CSRF, Code, Kind, Title, Podcast string
}

func (s *server) sharesPage(w http.ResponseWriter, r *http.Request, status int, errMsg, typed string) {
	s.sharesPageCap(w, r, status, errMsg, typed, "")
}

func (s *server) sharesPageCap(w http.ResponseWriter, r *http.Request, status int, errMsg, typed, typedCap string) {
	today, err := s.sh.CountSharesCreatedSince(r.Context(), store.ShareDay(s.now()))
	if err != nil {
		s.fail(w, "share count")
		return
	}
	limit, err := s.sh.ShareDailyCap(r.Context())
	if err != nil {
		s.fail(w, "share cap read")
		return
	}
	if typedCap == "" {
		typedCap = strconv.Itoa(limit)
	}
	s.render(w, status, "shares", sharesPage{Email: identity(r).Email, Error: errMsg, Code: typed, Done: r.URL.Query().Get("done") == "1" && errMsg == "",
		CSRF: s.csrfToken(identity(r)), Today: today, Cap: limit, CapTyped: typedCap})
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
		s.render(w, http.StatusOK, "takedown", takedownPage{CSRF: s.csrfToken(identity(r)), Code: rec.Code, Kind: rec.Kind, Title: withoutFeedURL(rec.Title, rec.FeedURL), Podcast: withoutFeedURL(rec.PodcastTitle, rec.FeedURL)})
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

// setCap changes the global daily cap on new share links. The cap is read from
// the database on every creation, so the change applies to the next request in
// every process: there is no cache to drop. The audit line is fixed text and
// the two numbers.
func (s *server) setCap(w http.ResponseWriter, r *http.Request) {
	typed := strings.TrimSpace(r.PostForm.Get("daily_cap"))
	refuse := func(msg string) { s.sharesPageCap(w, r, http.StatusUnprocessableEntity, msg, "", typed) }
	if len(r.PostForm["daily_cap"]) != 1 {
		typed = ""
		refuse("Send the cap exactly once. Nothing was changed.")
		return
	}
	n, ok := parseCap(typed)
	if !ok {
		refuse(fmt.Sprintf("The daily cap must be a whole number from 1 to %d. Nothing was changed.", store.MaxShareDailyCap))
		return
	}
	old, err := s.sh.ShareDailyCap(r.Context())
	if err != nil {
		s.fail(w, "share cap read")
		return
	}
	if err := s.sh.SetShareDailyCap(r.Context(), n, s.now()); err != nil {
		var ve *store.ValidationError
		if errors.As(err, &ve) {
			refuse("The daily cap " + ve.Reason + ". Nothing was changed.")
			return
		}
		s.fail(w, "share cap set")
		return
	}
	s.log.Info("share daily cap changed", "publisher", identity(r).Email, "old", old, "new", n)
	http.Redirect(w, r, "/shares", http.StatusSeeOther)
}

// parseCap reads a whole number of ASCII digits from 1 to MaxShareDailyCap.
func parseCap(v string) (int, bool) { return parseCapMax(v, store.MaxShareDailyCap) }

// parseCapMax reads a whole number of ASCII digits from 1 to max (at most six
// digits, so the conversion cannot overflow).
func parseCapMax(v string, max int) (int, bool) {
	if v == "" || len(v) > 6 {
		return 0, false
	}
	for _, c := range v {
		if c < '0' || c > '9' {
			return 0, false
		}
	}
	n, err := strconv.Atoi(v)
	return n, err == nil && n >= 1 && n <= max
}

// withoutFeedURL is text with every copy of feedURL removed: the page never
// shows the feed URL. Same rule as withoutFeedURL in internal/httpapi (the
// share page); kept local because admin does not import httpapi.
func withoutFeedURL(text, feedURL string) string {
	if feedURL == "" {
		return text
	}
	return strings.TrimSpace(strings.ReplaceAll(text, feedURL, ""))
}
