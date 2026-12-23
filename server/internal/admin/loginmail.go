package admin

import (
	"fmt"
	"net/http"
	"strconv"
	"strings"

	"blackholecast/server/internal/store"
)

// The login mail page (S9 of odd/tasks/launch-fixes.md): the maintainer sees
// how many login code emails were counted today (UTC) and sets the global daily
// cap. The count is what the store counts against the cap, so the page and the
// refusals agree. Nothing about anyone is shown or logged: only the two
// numbers, and on a change the publisher and the old and new cap.

type loginMailPage struct {
	Email, Error, CSRF string
	Today, Cap         int
	CapTyped           string
}

func (s *server) loginMailPage(w http.ResponseWriter, r *http.Request, status int, errMsg, typedCap string) {
	today, err := s.lm.CountLoginMailSince(r.Context(), store.ShareDay(s.now()))
	if err != nil {
		s.fail(w, "login mail count")
		return
	}
	limit, err := s.lm.LoginMailDailyCap(r.Context())
	if err != nil {
		s.fail(w, "login mail cap read")
		return
	}
	if typedCap == "" {
		typedCap = strconv.Itoa(limit)
	}
	s.render(w, status, "loginmail", loginMailPage{Email: identity(r).Email, Error: errMsg, CSRF: s.csrfToken(identity(r)), Today: today, Cap: limit, CapTyped: typedCap})
}

func (s *server) loginMail(w http.ResponseWriter, r *http.Request) {
	s.loginMailPage(w, r, http.StatusOK, "", "")
}

// setLoginMailCap changes the global daily cap on login code emails. The cap is
// read from the database on every code request, so the change applies to the
// next request in every process: there is no cache to drop.
func (s *server) setLoginMailCap(w http.ResponseWriter, r *http.Request) {
	typed := strings.TrimSpace(r.PostForm.Get("daily_cap"))
	refuse := func(msg string) { s.loginMailPage(w, r, http.StatusUnprocessableEntity, msg, typed) }
	if len(r.PostForm["daily_cap"]) != 1 {
		typed = ""
		refuse("Send the cap exactly once. Nothing was changed.")
		return
	}
	n, ok := parseCapMax(typed, store.MaxLoginMailDailyCap)
	if !ok {
		refuse(fmt.Sprintf("The daily cap must be a whole number from 1 to %d. Nothing was changed.", store.MaxLoginMailDailyCap))
		return
	}
	old, err := s.lm.LoginMailDailyCap(r.Context())
	if err != nil {
		s.fail(w, "login mail cap read")
		return
	}
	if err := s.lm.SetLoginMailDailyCap(r.Context(), n, s.now()); err != nil {
		s.fail(w, "login mail cap set")
		return
	}
	s.log.Info("login mail daily cap changed", "publisher", identity(r).Email, "old", old, "new", n)
	http.Redirect(w, r, "/login-mail", http.StatusSeeOther)
}
