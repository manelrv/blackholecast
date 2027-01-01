package httpapi

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"net/mail"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/store"
)

const (
	defaultCodePerEmail = 5
	// codePerEmailDay is the most login codes one address gets in 24 hours,
	// on top of defaultCodePerEmail an hour (S10 of odd/tasks/launch-fixes.md).
	codePerEmailDay  = 10
	defaultCodePerIP = 20
	// ReviewCodePerHour and ReviewCodePerDay replace the per-address limits
	// above for the App Store review address: reviewers sign in on several
	// devices and must not meet a 429. They stay low because the review code is
	// fixed and every request gives 5 more guesses: at most 50 an hour and 150
	// a day, plus 5 from a code issued just before the window (55 and 155).
	ReviewCodePerHour     = 10
	ReviewCodePerDay      = 30
	defaultCodeRateWindow = time.Hour

	codeTTL         = 10 * time.Minute
	maxCodeAttempts = 5
	accessTokenTTL  = time.Hour
	refreshTokenTTL = 90 * 24 * time.Hour
	maxEmailLen     = 254
	maxDeviceRunes  = 64
	maxAuthBody     = 4 << 10
)

// WithStore enables the account routes (/v1/auth/*, /v1/account). Without it
// they answer 503 accounts_unavailable and the rest of the server works.
func WithStore(s store.Store) Option { return func(c *config) { c.store = s } }

// WithMailer sets how login codes are sent. Without it code requests answer
// 503 mail_unavailable.
func WithMailer(m mailer.Mailer) Option { return func(c *config) { c.mailer = m } }

// WithCodeRateLimits sets the login code budgets per window: per email
// address (default 5) and per client IP (default 20), window default 1 hour.
func WithCodeRateLimits(perEmail, perIP int, window time.Duration) Option {
	return func(c *config) { c.codePerEmail, c.codePerIP, c.codeRateWin = perEmail, perIP, window }
}

// ReviewAccount lets one address sign in with a fixed code instead of an
// emailed one, for app store reviewers, who cannot receive the email. A code
// request for that address sends no email and stores the fixed code exactly
// like an emailed one: same 10-minute expiry, single use, attempt limit and
// per-email and per-IP budgets. Every other address is unaffected.
func ReviewAccount(email, code string) (Option, error) {
	e, ok := normalizeEmail(email)
	if !ok {
		return nil, errors.New("review account email is not a valid address")
	}
	if !isSixDigits(code) {
		return nil, errors.New("review account code must be 6 digits")
	}
	return func(c *config) { c.reviewEmail, c.reviewCode = e, code }, nil
}

// LoginMailAlerter is told about the login code emails so it can warn the
// maintainer when the global daily budget (S9) nears its end (S11). Both calls
// must return at once and never fail: the work is the alerter's, in the
// background. now is the instant the request was evaluated at.
type LoginMailAlerter interface {
	// Sent: the provider accepted the mail of a code.
	Sent(now time.Time)
	// Refused: the global daily cap refused a code request when it counted
	// used emails against a cap of limit (the figures the store refused with).
	Refused(now time.Time, used, limit int)
}

// WithLoginMailAlert sets who is told about login code emails (default: nobody).
func WithLoginMailAlert(a LoginMailAlerter) Option { return func(c *config) { c.loginMailAlert = a } }

type accounts struct {
	cfg     config
	ipLimit *rateLimiter
	subs    *submissions
}

func registerAccountRoutes(mux *http.ServeMux, cfg config) {
	a := &accounts{cfg: cfg, ipLimit: newRateLimiter(cfg.codePerIP, cfg.codeRateWin, cfg.now), subs: newSubmissions(maxSubmitUsers)}
	mux.HandleFunc("POST /v1/auth/code", a.available(a.requestCode))
	mux.HandleFunc("POST /v1/auth/token", a.available(a.exchangeCode))
	mux.HandleFunc("POST /v1/auth/refresh", a.available(a.refresh))
	mux.HandleFunc("POST /v1/auth/logout", a.available(a.authed(a.logout)))
	mux.HandleFunc("GET /v1/account", a.available(a.authed(a.getAccount)))
	mux.HandleFunc("DELETE /v1/account", a.available(a.authed(a.deleteAccount)))
	mux.HandleFunc("POST /v1/sync", a.available(a.authed(a.sync)))
	mux.HandleFunc("PUT /v1/transcripts/{id}", a.available(a.transcriptsAvailable(a.authed(a.putTranscript))))
	mux.HandleFunc("GET /v1/transcripts/{id}", a.available(a.transcriptsAvailable(a.authed(a.getTranscript))))
	mux.HandleFunc("POST /v1/podcasts/submit", a.available(a.authed(a.submitPodcast)))
}

// available answers 503 accounts_unavailable when no database is configured.
func (a *accounts) available(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if a.cfg.store == nil {
			writeError(w, http.StatusServiceUnavailable, "accounts_unavailable", "accounts are not configured on this server")
			return
		}
		next(w, r)
	}
}

// authed requires a valid bearer access token. Exactly one Authorization
// header with the (case-insensitive) Bearer scheme is accepted.
func (a *accounts) authed(next func(http.ResponseWriter, *http.Request, store.Session)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		reject := func() {
			writeError(w, http.StatusUnauthorized, "unauthorized", "missing or invalid access token")
		}
		vals := r.Header.Values("Authorization")
		if len(vals) != 1 {
			reject()
			return
		}
		scheme, tok, ok := strings.Cut(vals[0], " ")
		if !ok || !strings.EqualFold(scheme, "Bearer") || tok == "" {
			reject()
			return
		}
		sess, err := a.cfg.store.Authenticate(r.Context(), hashToken(tok), a.cfg.now())
		switch {
		case errors.Is(err, store.ErrInvalidToken):
			reject()
		case err != nil:
			a.internal(w, r, "authenticate")
		default:
			next(w, r, sess)
		}
	}
}

// internal answers 500 with a fixed body. Only the operation name is logged:
// driver errors can embed hosts, values or addresses.
func (a *accounts) internal(w http.ResponseWriter, r *http.Request, op string) {
	if r.Context().Err() != nil {
		return // the client went away
	}
	a.cfg.stats.StoreError(op)
	a.cfg.logger.Error("store operation failed", "op", op)
	writeError(w, http.StatusInternalServerError, "internal_error", "internal error")
}

func writeRetry(w http.ResponseWriter, retry time.Duration) {
	secs := int((retry + time.Second - 1) / time.Second)
	if secs < 1 {
		secs = 1
	}
	w.Header().Set("Retry-After", strconv.Itoa(secs))
	writeError(w, http.StatusTooManyRequests, "rate_limited", "too many requests")
}

// writeLoginMailLimit answers a code request the global daily login email cap
// refused (S9 of odd/tasks/launch-fixes.md): 429 with its own error code, so
// the app can tell it from the per-client rate limit, and Retry-After the
// seconds to the next UTC midnight, when the count starts again.
func writeLoginMailLimit(w http.ResponseWriter, now time.Time) {
	now = now.UTC()
	next := store.ShareDay(now).AddDate(0, 0, 1)
	secs := int((next.Sub(now) + time.Second - 1) / time.Second)
	w.Header().Set("Retry-After", strconv.Itoa(max(secs, 1)))
	writeError(w, http.StatusTooManyRequests, "login_mail_limit", "too many sign-in emails were sent today; try again after midnight UTC")
}

func badRequest(w http.ResponseWriter, msg string) {
	writeError(w, http.StatusBadRequest, "invalid_request", msg)
}

// decodeBody reads one small JSON object; anything else is a 400.
func decodeBody(w http.ResponseWriter, r *http.Request, v any) bool {
	return decodeBodyLimit(w, r, v, maxAuthBody)
}

// decodeBodyLimit is decodeBody with a body size limit in bytes.
func decodeBodyLimit(w http.ResponseWriter, r *http.Request, v any, limit int64) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	if err := dec.Decode(v); err != nil {
		badRequest(w, "body must be a JSON object")
		return false
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		badRequest(w, "body must be a single JSON object")
		return false
	}
	return true
}

// normalizeEmail trims and lower-cases an address and reports whether it is a
// plain address (no display name, spaces or control characters).
func normalizeEmail(s string) (string, bool) {
	e := strings.ToLower(strings.TrimSpace(s))
	if e == "" || len(e) > maxEmailLen || !utf8.ValidString(e) {
		return "", false
	}
	for _, r := range e {
		if unicode.IsSpace(r) || unicode.IsControl(r) {
			return "", false
		}
	}
	addr, err := mail.ParseAddress(e)
	if err != nil || addr.Address != e {
		return "", false
	}
	at := strings.LastIndexByte(e, '@')
	domain := e[at+1:]
	if at < 1 || !strings.Contains(domain, ".") || strings.HasPrefix(domain, ".") || strings.HasSuffix(domain, ".") {
		return "", false
	}
	return e, true
}

func hashToken(tok string) []byte { h := sha256.Sum256([]byte(tok)); return h[:] }

func randomToken() (tok string, hash []byte, err error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", nil, err
	}
	tok = base64.RawURLEncoding.EncodeToString(b)
	return tok, hashToken(tok), nil
}

func (a *accounts) newTokens() (access, refresh string, t store.Tokens, err error) {
	now := a.cfg.now()
	access, t.AccessHash, err = randomToken()
	if err != nil {
		return
	}
	refresh, t.RefreshHash, err = randomToken()
	t.AccessExpires, t.RefreshExpires = now.Add(accessTokenTTL), now.Add(refreshTokenTTL)
	return
}

func saltedHash(salt []byte, code string) []byte {
	h := sha256.Sum256(append(append([]byte{}, salt...), code...))
	return h[:]
}

type accountJSON struct {
	ID        string    `json:"id"`
	Email     string    `json:"email"`
	CreatedAt time.Time `json:"created_at"`
}

type tokenResponse struct {
	AccessToken     string      `json:"access_token"`
	AccessExpiresAt time.Time   `json:"access_expires_at"`
	RefreshToken    string      `json:"refresh_token"`
	User            accountJSON `json:"user"`
}

func toAccount(u store.User) accountJSON {
	return accountJSON{ID: u.ID, Email: u.Email, CreatedAt: u.CreatedAt.UTC()}
}

func writeNoStore(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, status, v)
}

// ---- POST /v1/auth/code ----

type codeRequest struct {
	Email  string `json:"email"`
	Locale string `json:"locale"`
}

func (a *accounts) requestCode(w http.ResponseWriter, r *http.Request) {
	// Missing mail configuration is checked first: it is a server state, so it
	// must neither spend the client's rate budget nor depend on the body.
	if a.cfg.mailer == nil {
		writeError(w, http.StatusServiceUnavailable, "mail_unavailable", "email is not configured on this server")
		return
	}
	if ok, retry := a.ipLimit.allow(clientIP(r, a.cfg.trustCFIP)); !ok {
		writeRetry(w, retry)
		return
	}
	var req codeRequest
	if !decodeBody(w, r, &req) {
		return
	}
	email, ok := normalizeEmail(req.Email)
	if !ok {
		badRequest(w, "email is not a valid address")
		return
	}

	n, err := rand.Int(rand.Reader, big.NewInt(1_000_000))
	salt := make([]byte, 16)
	if err == nil {
		_, err = rand.Read(salt)
	}
	if err != nil {
		a.internal(w, r, "random")
		return
	}
	code := fmt.Sprintf("%06d", n.Int64())
	review := a.cfg.reviewEmail != "" && email == a.cfg.reviewEmail
	if review {
		code = a.cfg.reviewCode
	}
	now := a.cfg.now() // the one clock read of this request: the store, the Retry-After and the alert all use it
	// Reserve the code INACTIVE: earlier codes are voided and the per-email
	// budget is spent in the same transaction. Only a send the provider
	// accepted activates it, so a failed or uncertain send leaves no usable
	// code whatever happens to the store afterwards (fail closed).
	perAddress, dayMax := store.RateLimit{Max: a.cfg.codePerEmail, Window: a.cfg.codeRateWin}, codePerEmailDay
	if review {
		perAddress, dayMax = store.RateLimit{Max: ReviewCodePerHour, Window: time.Hour}, ReviewCodePerDay
	}
	id, err := a.cfg.store.ReserveLoginCode(r.Context(), store.NewLoginCode{
		Email: email, Salt: salt, Hash: saltedHash(salt, code), Now: now, Expires: now.Add(codeTTL),
		DayMax: dayMax, NoMail: review,
	}, perAddress)
	var limited *store.RateLimitedError
	switch {
	case errors.As(err, &limited):
		// The hourly and the daily per-address limits answer the same, for
		// every address: no account enumeration.
		a.cfg.stats.LoginCodeRefusedByAddress()
		writeRetry(w, limited.RetryAfter)
		return
	case errors.Is(err, store.ErrLoginMailLimit):
		a.cfg.stats.LoginCodeRefusedByCap()
		var capped *store.LoginMailLimitError
		if a.cfg.loginMailAlert != nil && errors.As(err, &capped) {
			a.cfg.loginMailAlert.Refused(now, capped.Used, capped.Cap)
		}
		writeLoginMailLimit(w, now)
		return
	case err != nil:
		a.internal(w, r, "reserve login code")
		return
	}

	// The remaining writes must finish even if the client disconnects.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), 5*time.Second)
	defer cancel()
	// The review account gets no email: the reviewer has the fixed code from
	// the store review notes.
	if !review {
		if err := a.sendCode(r, email, req.Locale, code, salt); err != nil {
			_ = a.cfg.store.VoidLoginCode(ctx, id) // hygiene only: the reservation is unusable without this write
			// 503, not 502: behind Cloudflare a 502 body is replaced by its own
			// error page, so the app would never see the code.
			writeError(w, http.StatusServiceUnavailable, "mail_failed", "could not send the email")
			return
		}
		a.cfg.stats.LoginCodeSent()
		if a.cfg.loginMailAlert != nil {
			a.cfg.loginMailAlert.Sent(now)
		}
	}
	if err := a.cfg.store.ActivateLoginCode(ctx, id); err != nil {
		a.internal(w, r, "activate login code")
		return
	}
	if review {
		a.cfg.logger.Info("review account code issued")
	}
	w.WriteHeader(http.StatusAccepted)
}

// sendCode emails a login code. A failure is logged as a fixed category and
// status only; the error never carries the address.
func (a *accounts) sendCode(r *http.Request, email, locale, code string, salt []byte) error {
	subject, text, html := mailer.LoginCode(locale, code)
	err := a.cfg.mailer.Send(r.Context(), mailer.Message{
		To: email, Subject: subject, Text: text, HTML: html, IdempotencyKey: "login-code-" + hex.EncodeToString(salt),
	})
	if err != nil {
		// Fixed category and status only; the error never carries the address.
		attrs := []any{}
		var me *mailer.Error
		kind := "other"
		if errors.As(err, &me) {
			kind = me.Kind
			attrs = append(attrs, "kind", me.Kind, "status", me.Status)
			if me.Name != "" {
				attrs = append(attrs, "provider_error", me.Name)
			}
		}
		a.cfg.stats.MailFailure(kind)
		a.cfg.logger.Warn("mail send failed", attrs...)
	}
	return err
}

// ---- POST /v1/auth/token ----

type tokenRequest struct {
	Email      string `json:"email"`
	Code       string `json:"code"`
	DeviceName string `json:"device_name"`
}

func isSixDigits(s string) bool {
	if len(s) != 6 {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

func (a *accounts) exchangeCode(w http.ResponseWriter, r *http.Request) {
	var req tokenRequest
	if !decodeBody(w, r, &req) {
		return
	}
	email, ok := normalizeEmail(req.Email)
	if !ok {
		badRequest(w, "email is not a valid address")
		return
	}
	if !isSixDigits(req.Code) {
		badRequest(w, "code must be 6 digits")
		return
	}
	device := strings.TrimSpace(req.DeviceName)
	if !utf8.ValidString(device) || utf8.RuneCountInString(device) > maxDeviceRunes || strings.IndexFunc(device, unicode.IsControl) >= 0 {
		badRequest(w, "device_name must be at most 64 characters")
		return
	}
	access, refresh, tokens, err := a.newTokens()
	if err != nil {
		a.internal(w, r, "random")
		return
	}
	code := req.Code
	user, err := a.cfg.store.SignIn(r.Context(), store.SignInParams{
		Email: email, MaxAttempts: maxCodeAttempts, DeviceName: device, Tokens: tokens, Now: a.cfg.now(),
		Check: func(salt, hash []byte) bool {
			return subtle.ConstantTimeCompare(saltedHash(salt, code), hash) == 1
		},
	})
	switch {
	case errors.Is(err, store.ErrInvalidCode):
		writeError(w, http.StatusBadRequest, "invalid_code", "the code is not valid")
	case errors.Is(err, store.ErrCodeExpired):
		writeError(w, http.StatusBadRequest, "code_expired", "the code has expired, request a new one")
	case errors.Is(err, store.ErrTooManyAttempts):
		writeError(w, http.StatusTooManyRequests, "too_many_attempts", "too many wrong attempts, request a new code")
	case err != nil:
		a.internal(w, r, "sign in")
	default:
		if user.Created {
			a.cfg.stats.AccountCreated()
		}
		writeNoStore(w, http.StatusOK, tokenResponse{
			AccessToken: access, AccessExpiresAt: tokens.AccessExpires.UTC(), RefreshToken: refresh, User: toAccount(user),
		})
	}
}

// ---- POST /v1/auth/refresh ----

type refreshRequest struct {
	RefreshToken string `json:"refresh_token"`
}

func (a *accounts) refresh(w http.ResponseWriter, r *http.Request) {
	var req refreshRequest
	if !decodeBody(w, r, &req) {
		return
	}
	if req.RefreshToken == "" || len(req.RefreshToken) > 256 {
		badRequest(w, "refresh_token is required")
		return
	}
	access, refresh, tokens, err := a.newTokens()
	if err != nil {
		a.internal(w, r, "random")
		return
	}
	user, err := a.cfg.store.Refresh(r.Context(), hashToken(req.RefreshToken), tokens, a.cfg.now())
	switch {
	case errors.Is(err, store.ErrInvalidToken):
		writeError(w, http.StatusUnauthorized, "invalid_refresh_token", "invalid refresh token")
	case err != nil:
		a.internal(w, r, "refresh")
	default:
		writeNoStore(w, http.StatusOK, tokenResponse{
			AccessToken: access, AccessExpiresAt: tokens.AccessExpires.UTC(), RefreshToken: refresh, User: toAccount(user),
		})
	}
}

// ---- bearer routes ----

func (a *accounts) logout(w http.ResponseWriter, r *http.Request, s store.Session) {
	if err := a.cfg.store.Logout(r.Context(), s.ID); err != nil {
		a.internal(w, r, "logout")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *accounts) getAccount(w http.ResponseWriter, r *http.Request, s store.Session) {
	u, err := a.cfg.store.GetUser(r.Context(), s.UserID)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeError(w, http.StatusUnauthorized, "unauthorized", "missing or invalid access token")
	case err != nil:
		a.internal(w, r, "get user")
	default:
		writeNoStore(w, http.StatusOK, toAccount(u))
	}
}

func (a *accounts) deleteAccount(w http.ResponseWriter, r *http.Request, s store.Session) {
	err := a.cfg.store.DeleteUser(r.Context(), s.UserID)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeError(w, http.StatusUnauthorized, "unauthorized", "missing or invalid access token")
	case err != nil:
		a.internal(w, r, "delete user")
	default:
		a.cfg.stats.AccountDeleted()
		w.WriteHeader(http.StatusNoContent)
	}
}
