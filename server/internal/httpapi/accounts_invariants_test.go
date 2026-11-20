package httpapi_test

import (
	"context"
	"net/http/httptest"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/store"
	"blackholecast/server/internal/store/pgtest"
)

func raceAccounts(a, b func() *httptest.ResponseRecorder) (*httptest.ResponseRecorder, *httptest.ResponseRecorder) {
	start := make(chan struct{})
	x, y := make(chan *httptest.ResponseRecorder, 1), make(chan *httptest.ResponseRecorder, 1)
	go func() { <-start; x <- a() }()
	go func() { <-start; y <- b() }()
	close(start)
	return <-x, <-y
}

func TestAccountRacesOnPostgres(t *testing.T) {
	s, err := store.Open(context.Background(), pgtest.SchemaURL(t))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Close)
	setup := func(t *testing.T) *env { return newEnv(t, httpapi.WithStore(s)) }
	t.Run("two wrong guesses burn the code", func(t *testing.T) {
		e := setup(t)
		const email = "guesses@example.com"
		if r := e.requestCode(email); r.Code != 202 {
			t.Fatalf("code request: %d", r.Code)
		}
		code := e.mail.lastCode(t)
		wrong := "000000"
		if wrong == code {
			wrong = "000001"
		}
		exchange := func(c string) *httptest.ResponseRecorder {
			return e.call("POST", "/v1/auth/token", map[string]string{"email": email, "code": c}, nil)
		}
		for i := 0; i < 3; i++ {
			e.wantError(exchange(wrong), 400, "invalid_code")
		}
		a, b := raceAccounts(func() *httptest.ResponseRecorder { return exchange(wrong) },
			func() *httptest.ResponseRecorder { return exchange(wrong) })
		if a.Code == 429 {
			a, b = b, a
		}
		e.wantError(a, 400, "invalid_code")
		e.wantError(b, 429, "too_many_attempts")
		e.wantError(exchange(code), 429, "too_many_attempts")
	})
	t.Run("same refresh token rotates once; the parallel retry is refused without revoking", func(t *testing.T) {
		e := setup(t)
		first := e.signIn("same@example.com", "phone")
		refresh := func() *httptest.ResponseRecorder { return e.refresh(first.RefreshToken) }
		a, b := raceAccounts(refresh, refresh)
		if b.Code == 200 {
			a, b = b, a
		}
		if a.Code != 200 {
			t.Fatalf("rotation: %d", a.Code)
		}
		e.wantError(b, 401, "invalid_refresh_token")
		// Within the 30 s grace window the losing request is a retry of the
		// same rotation (lost response, parallel refresh): the winner's
		// tokens stay valid.
		pair := decode[tokenResp](t, a)
		if got := e.call("GET", "/v1/account", nil, bearer(pair.AccessToken)); got.Code != 200 {
			t.Fatalf("winner's access token revoked: %d", got.Code)
		}
		if got := e.refresh(pair.RefreshToken); got.Code != 200 {
			t.Fatalf("winner's refresh token revoked: %d", got.Code)
		}
	})
	t.Run("rotated and current refresh tokens race", func(t *testing.T) {
		e := setup(t)
		first := e.signIn("mixed@example.com", "phone")
		r := e.refresh(first.RefreshToken)
		if r.Code != 200 {
			t.Fatalf("initial rotation: %d", r.Code)
		}
		current := decode[tokenResp](t, r)
		// Past the 30 s grace window, so the replay of the first token is
		// theft whatever the order: the session must end up revoked.
		e.clock.advance(31 * time.Second)
		a, b := raceAccounts(func() *httptest.ResponseRecorder { return e.refresh(first.RefreshToken) },
			func() *httptest.ResponseRecorder { return e.refresh(current.RefreshToken) })
		if b.Code == 200 {
			pair := decode[tokenResp](t, b)
			if got := e.call("GET", "/v1/account", nil, bearer(pair.AccessToken)); got.Code != 401 {
				t.Errorf("new access survived reuse (replay %d, rotation %d): %d", a.Code, b.Code, got.Code)
			}
		}
		e.wantError(a, 401, "invalid_refresh_token")
		if b.Code != 200 {
			e.wantError(b, 401, "invalid_refresh_token")
		}
	})
}

type failingDelivery func(mailer.Message) error

func (f failingDelivery) Send(_ context.Context, m mailer.Message) error { return f(m) }

func TestCodeRequestFailsClosedIfMailAndStoreFail(t *testing.T) {
	e := newEnv(t)
	var sent string
	m := failingDelivery(func(msg mailer.Message) error {
		sent = sixDigits.FindString(msg.Text)
		e.st.FailNext(context.DeadlineExceeded)
		return &mailer.Error{Kind: "network"}
	})
	e.h = httpapi.NewHandler(httpapi.WithStore(e.st), httpapi.WithMailer(m), httpapi.WithClock(e.clock.now))
	const email = "delivery@example.com"
	e.wantError(e.requestCode(email), 503, "mail_failed")
	if sent == "" {
		t.Fatal("no code reached the fake mailer")
	}
	e.wantError(e.call("POST", "/v1/auth/token", map[string]string{"email": email, "code": sent}, nil), 400, "invalid_code")
}
