package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"blackholecast/server/internal/radiobrowser"
)

const validCurated = `[{"id":"curated:es-test-fm","country":"ES","name":"Test FM","streamUrl":"https://t.example/live.m3u8",
 "homepage":"https://t.example/","favicon":"https://t.example/l.png","source":"https://t.example/directe","languages":["ca"],"tags":["news"]},
 {"id":"11111111-1111-4111-8111-111111111111","country":"FR","name":"Radio Un","streamUrl":"http://u.example/live","source":"https://u.example/","languages":[],"tags":[]}]`

func TestParseCuratedRadioAcceptsAValidList(t *testing.T) {
	got, err := parseCuratedRadio([]byte(validCurated))
	if err != nil || len(got) != 2 {
		t.Fatalf("got %v, %v", got, err)
	}
	a, b := got[0], got[1]
	if a.ID != "curated:es-test-fm" || !a.Curated || !a.HLS || *a.CountryCode != "ES" || *a.Homepage != "https://t.example/" ||
		*a.Favicon != "https://t.example/l.png" || a.Codec != nil || a.Bitrate != nil {
		t.Errorf("first = %+v", a)
	}
	if b.HLS || b.Homepage != nil || b.Favicon != nil || b.Languages == nil || b.Tags == nil || !b.Curated {
		t.Errorf("second = %+v", b)
	}
}

func TestParseCuratedRadioRejectsABadList(t *testing.T) {
	good := `{"id":"curated:a","country":"ES","name":"A","streamUrl":"https://a.example/s","source":"https://a.example/"}`
	with := func(old, new string) string { return "[" + strings.Replace(good, old, new, 1) + "]" }
	for name, data := range map[string]string{
		"not json":            `nope`,
		"not a list":          `{}`,
		"trailing data":       "[" + good + "] []",
		"null":                `null`,
		"extra bracket":       "[" + good + "]]",
		"unknown field":       with(`"name":"A"`, `"name":"A","stationuuid":"x"`),
		"id missing":          with(`"id":"curated:a",`, ``),
		"id no prefix":        with(`"curated:a"`, `"a"`),
		"id upper":            with(`"curated:a"`, `"curated:A"`),
		"id uppercase uuid":   with(`"curated:a"`, `"11111111-1111-4111-8111-11111111111F"`),
		"id too long":         with(`"curated:a"`, `"curated:`+strings.Repeat("a", 80)+`"`),
		"repeated id":         "[" + good + "," + good + "]",
		"country lower":       with(`"ES"`, `"es"`),
		"country 3":           with(`"ES"`, `"ESP"`),
		"name empty":          with(`"name":"A"`, `"name":""`),
		"name padded":         with(`"name":"A"`, `"name":" A"`),
		"stream missing":      with(`"streamUrl":"https://a.example/s",`, ``),
		"stream rtsp":         with(`https://a.example/s`, `rtsp://a.example/s`),
		"stream userinfo":     with(`https://a.example/s`, `https://u:p@a.example/s`),
		"stream no host":      with(`https://a.example/s`, `https:///s`),
		"source missing":      with(`,"source":"https://a.example/"`, ``),
		"source ftp":          with(`"source":"https://a.example/"`, `"source":"ftp://a.example/"`),
		"homepage bad":        with(`"name":"A"`, `"name":"A","homepage":"javascript:1"`),
		"favicon http":        with(`"name":"A"`, `"name":"A","favicon":"http://a.example/l.png"`),
		"language upper":      with(`"name":"A"`, `"name":"A","languages":["CA"]`),
		"language with space": with(`"name":"A"`, `"name":"A","languages":["c a"]`),
	} {
		t.Run(name, func(t *testing.T) {
			if got, err := parseCuratedRadio([]byte(data)); err == nil {
				t.Errorf("accepted: %+v", got)
			}
		})
	}
}

func TestLoadCuratedRadioPanicsOnABadFileLikeCuratedHome(t *testing.T) {
	defer func() {
		r := recover()
		if s, _ := r.(string); !strings.HasPrefix(s, "httpapi: curated_radio.json: ") {
			t.Errorf("recover() = %v", r)
		}
	}()
	loadCuratedRadio([]byte(`[{"id":"x"}]`))
	t.Error("no panic")
}

// The handler is built at start: a bad curated file stops the server there,
// not at the first request.
func TestNewHandlerPanicsAtStartWithABadCuratedList(t *testing.T) {
	defer func() {
		if recover() == nil {
			t.Error("NewHandler accepted a bad curated list")
		}
	}()
	NewHandler(func(c *config) { c.radioData = []byte(`[{"id":"x"}]`) })
}

func TestEmbeddedCuratedRadioIsValidWithSourcesAndUniqueStreams(t *testing.T) {
	list, err := parseCuratedRadio(curatedRadioJSON)
	if err != nil {
		t.Fatal(err)
	}
	if len(list) == 0 {
		t.Fatal("empty curated list")
	}
	var entries []curatedEntry
	if err := json.Unmarshal(curatedRadioJSON, &entries); err != nil {
		t.Fatal(err)
	}
	streams := map[string]string{}
	for i, e := range entries {
		if e.Source == "" || e.Homepage == "" {
			t.Errorf("%s: a curated station needs its source and homepage", e.Name)
		}
		if other, dup := streams[streamKey(e.StreamURL)]; dup {
			t.Errorf("%s and %s share a stream", e.Name, other)
		}
		streams[streamKey(e.StreamURL)] = e.Name
		if list[i].ID != e.ID {
			t.Errorf("order changed at %d", i)
		}
	}
}

type radioStub struct{}

func (radioStub) Search(context.Context, radiobrowser.SearchParams) ([]radiobrowser.Station, error) {
	return nil, nil
}
func (radioStub) Popular(context.Context, string, int) ([]radiobrowser.Station, error) {
	return nil, nil
}
func (radioStub) ByID(context.Context, string) (*radiobrowser.Station, error) {
	return nil, radiobrowser.ErrNotFound
}

// A station whose id is ours ("curated:" prefix) is served from the file.
func TestStationByCuratedPrefixIDAndFeaturedUseTheGivenList(t *testing.T) {
	h := NewHandler(WithRadio(radioStub{}), WithRateLimit(100, 60e9), func(c *config) { c.radioData = []byte(validCurated) })
	get := func(target string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, target, nil))
		return rec
	}
	rec := get("/v1/radio/stations/curated:es-test-fm")
	want := `{"id":"curated:es-test-fm","name":"Test FM","streamUrl":"https://t.example/live.m3u8","homepage":"https://t.example/","favicon":"https://t.example/l.png","countryCode":"ES","languages":["ca"],"tags":["news"],"codec":null,"bitrate":null,"hls":true,"curated":true}`
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != want {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
	rec = get("/v1/radio/featured?country=es")
	if rec.Code != 200 || !strings.HasPrefix(rec.Body.String(), `{"stations":[{"id":"curated:es-test-fm"`) || strings.Contains(rec.Body.String(), "Radio Un") {
		t.Errorf("featured ES = %d %s", rec.Code, rec.Body)
	}
}
