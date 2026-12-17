package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

// fakeRadioBrowser answers every station request with one station and records
// the User-Agent it saw.
func fakeRadioBrowser(t *testing.T, code int) (url string, agents func() []string) {
	t.Helper()
	var mu sync.Mutex
	var seen []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		seen = append(seen, r.UserAgent())
		mu.Unlock()
		if code != http.StatusOK {
			http.Error(w, "down", code)
			return
		}
		_, _ = w.Write([]byte(`[{"stationuuid":"11111111-1111-4111-8111-111111111111","name":"Radio Uno","url_resolved":"https://a.example/live","lastcheckok":1}]`))
	}))
	t.Cleanup(srv.Close)
	return srv.URL, func() []string { mu.Lock(); defer mu.Unlock(); return append([]string(nil), seen...) }
}

const radioTarget = "/v1/radio/featured?country=FR"

func TestRadioIsOnByDefaultWithOurUserAgent(t *testing.T) {
	url, agents := fakeRadioBrowser(t, http.StatusOK)
	env := map[string]string{"BLACKHOLECAST_RADIO_BROWSER_URL": url}
	h := newHandler(func(k string) string { return env[k] })
	if got := status(h, radioTarget); got != http.StatusOK {
		t.Fatalf("radio status = %d, want 200 with no key and no switch", got)
	}
	if ua := agents(); len(ua) != 1 || !strings.HasPrefix(ua[0], "BlackholeCast-Server/") {
		t.Errorf("User-Agent = %v, want BlackholeCast-Server/<version>", ua)
	}
}

func TestRadioSwitch(t *testing.T) {
	url, agents := fakeRadioBrowser(t, http.StatusOK)
	for _, tc := range []struct {
		value string
		want  int
	}{
		{"true", 200}, {"1", 200}, {"false", 503}, {"0", 503}, {" FALSE ", 503}, {"maybe", 200}, {"", 200},
	} {
		t.Run(tc.value, func(t *testing.T) {
			env := map[string]string{"BLACKHOLECAST_RADIO_BROWSER_URL": url, "BLACKHOLECAST_RADIO_ENABLED": tc.value}
			h := newHandler(func(k string) string { return env[k] })
			if got := status(h, radioTarget); got != tc.want {
				t.Errorf("radio status = %d, want %d", got, tc.want)
			}
		})
	}
	if tc := len(agents()); tc != 4 {
		t.Errorf("upstream calls = %d, want 4 (a disabled radio never calls radio-browser)", tc)
	}
}

func TestRadioDisabledDoesNotAffectTheRestOfTheServer(t *testing.T) {
	h := newHandler(func(k string) string { return map[string]string{"BLACKHOLECAST_RADIO_ENABLED": "false"}[k] })
	if got := status(h, "/health"); got != http.StatusOK {
		t.Errorf("health = %d", got)
	}
	if got := status(h, "/v1/search/podcasts?q=x"); got != http.StatusServiceUnavailable {
		t.Errorf("search = %d, want its own 503", got)
	}
}

func TestRadioBrowserURLOverrideTakesSeveralServersInOrder(t *testing.T) {
	bad, _ := fakeRadioBrowser(t, http.StatusInternalServerError)
	good, _ := fakeRadioBrowser(t, http.StatusOK)
	env := map[string]string{"BLACKHOLECAST_RADIO_BROWSER_URL": " " + bad + " , " + good + ","}
	h := newHandler(func(k string) string { return env[k] })
	if got := status(h, radioTarget); got != http.StatusOK {
		t.Errorf("radio status = %d, want 200 after failing over to the second URL", got)
	}
}
