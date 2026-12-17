package httpapi_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/podcastindex"
	"blackholecast/server/internal/radiobrowser"
)

type fakeRadio struct {
	mu    sync.Mutex
	calls map[string]int
	err   error
	gate  chan struct{} // when set, every call waits for it to close

	search  []radiobrowser.Station
	popular []radiobrowser.Station
	byID    map[string]*radiobrowser.Station // missing: ErrNotFound

	lastSearch  radiobrowser.SearchParams
	lastCountry string
	lastLimit   int
}

func (f *fakeRadio) enter(name string) error {
	f.mu.Lock()
	if f.calls == nil {
		f.calls = map[string]int{}
	}
	f.calls[name]++
	gate, err := f.gate, f.err
	f.mu.Unlock()
	if gate != nil {
		<-gate
	}
	return err
}

func (f *fakeRadio) count(name string) int { f.mu.Lock(); defer f.mu.Unlock(); return f.calls[name] }
func (f *fakeRadio) setErr(err error)      { f.mu.Lock(); f.err = err; f.mu.Unlock() }
func (f *fakeRadio) setGate(g chan struct{}) {
	f.mu.Lock()
	f.gate = g
	f.mu.Unlock()
}

func (f *fakeRadio) Search(_ context.Context, p radiobrowser.SearchParams) ([]radiobrowser.Station, error) {
	err := f.enter("search")
	f.mu.Lock()
	f.lastSearch = p
	f.mu.Unlock()
	return f.search, err
}

func (f *fakeRadio) Popular(_ context.Context, country string, limit int) ([]radiobrowser.Station, error) {
	err := f.enter("popular")
	f.mu.Lock()
	f.lastCountry, f.lastLimit = country, limit
	f.mu.Unlock()
	return f.popular, err
}

func (f *fakeRadio) ByID(_ context.Context, id string) (*radiobrowser.Station, error) {
	if err := f.enter("byid"); err != nil {
		return nil, err
	}
	if s, ok := f.byID[id]; ok {
		return s, nil
	}
	return nil, radiobrowser.ErrNotFound
}

func newRadioHandler(f httpapi.RadioSource, clock *testClock, opts ...httpapi.Option) http.Handler {
	all := append([]httpapi.Option{httpapi.WithRadio(f), httpapi.WithClock(clock.now), httpapi.WithRateLimit(1000, time.Minute)}, opts...)
	return httpapi.NewHandler(all...)
}

func st(id, name, stream string, langs ...string) radiobrowser.Station {
	if langs == nil {
		langs = []string{}
	}
	return radiobrowser.Station{ID: id, Name: name, StreamURL: stream, Languages: langs, Tags: []string{}}
}

type stationsBody struct {
	Stations []map[string]any `json:"stations"`
}

func decodeStations(t *testing.T, rec *httptest.ResponseRecorder) []map[string]any {
	t.Helper()
	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	var b stationsBody
	if err := json.Unmarshal(rec.Body.Bytes(), &b); err != nil {
		t.Fatal(err)
	}
	return b.Stations
}

func ids(stations []map[string]any) []string {
	out := make([]string, len(stations))
	for i, s := range stations {
		out[i], _ = s["id"].(string)
	}
	return out
}

func idsEqual(got, want []string) bool { return strings.Join(got, ",") == strings.Join(want, ",") }

const (
	searchRadioURL   = "/v1/radio/search?q=rac"
	featuredRadioURL = "/v1/radio/featured?country=ES"
	stationRadioURL  = "/v1/radio/stations/11111111-1111-4111-8111-111111111111"
)

// The curated Spanish stations by id, in the order of curated_radio.json.
const (
	idRNE1      = "4a629927-b026-4cea-a093-4cf44ec69af5"
	idRAC1      = "4c289274-8f55-4e8e-b3e0-cbfff38df83b"
	idRAC105    = "6d5e38ec-02f3-44ba-a81c-301560593eef"
	idEuskadi   = "079f3295-f381-4ac2-8e83-d01d76e3c90f"
	idGalega    = "e4770979-0f0d-4893-bbbd-c66676c45aa3"
	idCanalSur  = "013b6039-7c0b-442e-9617-15c7f068a056"
	idAragon    = "e81ac601-8081-4059-b79d-4693ad74f09d"
	idExtrem    = "ce4c826f-89fa-414c-b08e-67e44d1d327f"
	curatedSpan = 31 // stations in the curated list
)

func TestRadioSearchMapsParamsAndResponse(t *testing.T) {
	f := &fakeRadio{search: []radiobrowser.Station{{
		ID: "11111111-1111-4111-8111-111111111111", Name: "Radio Uno", StreamURL: "https://a.example/live",
		Homepage: ptr("https://uno.example/"), Favicon: ptr("https://uno.example/l.png"), CountryCode: ptr("ES"),
		Languages: []string{"ca"}, Tags: []string{"news"}, Codec: ptr("AAC"), Bitrate: ptr(96), HLS: true,
	}, {
		ID: "22222222-2222-4222-8222-222222222222", Name: "Radio Dos", StreamURL: "http://b.example/live",
	}}}
	rec := do(newRadioHandler(f, &testClock{t: t0}), "/v1/radio/search?q=+R%C3%A0dio++Uno+&country=es&language=CA&tag=+News++Talk+&limit=12", "")
	if rec.Code != 200 {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body)
	}
	want := `{"stations":[{"id":"11111111-1111-4111-8111-111111111111","name":"Radio Uno","streamUrl":"https://a.example/live","homepage":"https://uno.example/","favicon":"https://uno.example/l.png","countryCode":"ES","languages":["ca"],"tags":["news"],"codec":"AAC","bitrate":96,"hls":true,"curated":false},` +
		`{"id":"22222222-2222-4222-8222-222222222222","name":"Radio Dos","streamUrl":"http://b.example/live","homepage":null,"favicon":null,"countryCode":null,"languages":[],"tags":[],"codec":null,"bitrate":null,"hls":false,"curated":false}]}`
	if got := strings.TrimSpace(rec.Body.String()); got != want {
		t.Fatalf("body = %s\nwant   %s", got, want)
	}
	p := f.lastSearch
	if p.Name != "Ràdio Uno" || p.CountryCode != "ES" || p.Language != "catalan" || p.Tag != "news talk" || p.Limit != 24 {
		t.Errorf("upstream params = %+v, want trimmed name, upper-case country, language name, lower-case tag, twice the limit", p)
	}
	if rec.Header().Get("X-Cache") != "" {
		t.Error("fresh answer marked stale")
	}
}

func TestRadioSearchDefaultsAndEmptyIsEmptyArray(t *testing.T) {
	f := &fakeRadio{}
	rec := do(newRadioHandler(f, &testClock{t: t0}), searchRadioURL, "")
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != `{"stations":[]}` {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
	if p := f.lastSearch; p.CountryCode != "" || p.Language != "" || p.Tag != "" || p.Limit != 40 {
		t.Errorf("upstream params = %+v, want no filters and twice the default limit 20", p)
	}
}

func TestRadioSearchTrimsToLimitAndAsksUpstreamForRoomUpToTheCap(t *testing.T) {
	var all []radiobrowser.Station
	for i := 0; i < 60; i++ {
		all = append(all, st("id-"+strconv.Itoa(i), "S"+strconv.Itoa(i), "https://h"+strconv.Itoa(i)+".example/s"))
	}
	f := &fakeRadio{search: all}
	got := decodeStations(t, do(newRadioHandler(f, &testClock{t: t0}), searchRadioURL+"&limit=50", ""))
	if len(got) != 50 || f.lastSearch.Limit != 100 {
		t.Errorf("returned %d, upstream limit %d; want 50 and 100", len(got), f.lastSearch.Limit)
	}
	got = decodeStations(t, do(newRadioHandler(f, &testClock{t: t0}), searchRadioURL+"&limit=3", ""))
	if len(got) != 3 {
		t.Errorf("returned %d, want 3", len(got))
	}
}

func TestRadioSearchValidation(t *testing.T) {
	for name, target := range map[string]string{
		"no q":            "/v1/radio/search",
		"blank q":         "/v1/radio/search?q=+",
		"q too long":      "/v1/radio/search?q=" + strings.Repeat("a", 201),
		"q repeated":      "/v1/radio/search?q=a&q=b",
		"country 3":       searchRadioURL + "&country=ESP",
		"country digits":  searchRadioURL + "&country=1a",
		"country repeat":  searchRadioURL + "&country=ES&country=FR",
		"language digits": searchRadioURL + "&language=e1",
		"language long":   searchRadioURL + "&language=" + strings.Repeat("a", 31),
		"tag too long":    searchRadioURL + "&tag=" + strings.Repeat("a", 51),
		"limit zero":      searchRadioURL + "&limit=0",
		"limit 51":        searchRadioURL + "&limit=51",
		"limit text":      searchRadioURL + "&limit=abc",
		"limit repeated":  searchRadioURL + "&limit=1&limit=2",
		"bad escape":      "/v1/radio/search?q=%zz",
	} {
		t.Run(name, func(t *testing.T) {
			f := &fakeRadio{}
			rec := do(newRadioHandler(f, &testClock{t: t0}), target, "")
			if rec.Code != 400 || errorCode(t, rec) != "invalid_request" {
				t.Fatalf("status = %d: %s", rec.Code, rec.Body)
			}
			if f.count("search") != 0 {
				t.Error("rejected request reached upstream")
			}
		})
	}
}

func TestRadioSearchDedupesHTTPAndHTTPSOfOneStreamPreferringHTTPS(t *testing.T) {
	f := &fakeRadio{search: []radiobrowser.Station{
		st("a", "Radio A", "http://stream.example:80/live"),
		st("b", "Radio B", "https://other.example/live"),
		st("c", "Radio A (https)", "https://STREAM.example/live"),
		st("d", "Radio D", "http://stream.example:8000/live"), // another port: another stream
	}}
	got := ids(decodeStations(t, do(newRadioHandler(f, &testClock{t: t0}), searchRadioURL, "")))
	if !idsEqual(got, []string{"c", "b", "d"}) {
		t.Errorf("ids = %v, want the https entry in the position of the first", got)
	}
}

func TestRadioSearchAnswersCuratedDataForACuratedID(t *testing.T) {
	f := &fakeRadio{search: []radiobrowser.Station{st(idRAC1, "Rac1 (radio-browser name)", "http://other.example/rac1")}}
	got := decodeStations(t, do(newRadioHandler(f, &testClock{t: t0}), searchRadioURL, ""))
	if len(got) != 1 || got[0]["name"] != "RAC1" || got[0]["curated"] != true ||
		got[0]["streamUrl"] != "https://playerservices.streamtheworld.com/api/livestream-redirect/RAC_1.mp3" {
		t.Errorf("got %v, want the curated RAC1 for its id", got)
	}
}

func TestRadioSearchIsCachedByNormalizedQuery(t *testing.T) {
	f := &fakeRadio{}
	h := newRadioHandler(f, &testClock{t: t0})
	do(h, "/v1/radio/search?q=Rac+Uno&country=es", "")
	do(h, "/v1/radio/search?q=%20rac%20%20uno&country=ES", "")
	if f.count("search") != 1 {
		t.Errorf("upstream calls = %d, want 1", f.count("search"))
	}
	do(h, "/v1/radio/search?q=rac+uno&country=ES&limit=5", "")
	do(h, "/v1/radio/search?q=rac+uno&country=ES&language=ca", "")
	do(h, "/v1/radio/search?q=rac+uno&country=ES&tag=news", "")
	if f.count("search") != 4 {
		t.Errorf("upstream calls = %d, want 4: limit, language and tag are part of the key", f.count("search"))
	}
}

func TestRadioFeaturedCuratedFirstThenPopular(t *testing.T) {
	f := &fakeRadio{popular: []radiobrowser.Station{
		st("p1", "Pop 1", "https://p1.example/s", "es"),
		st(idRAC1, "RAC1 again", "https://other.example/rac1", "ca"),                                         // curated id: not repeated
		st("p2", "Pop 2", "http://playerservices.streamtheworld.com:443/api/livestream-redirect/RAC105.mp3"), // not a curated stream
		st("p3", "Pop 3", "https://shoutcast.ccma.cat/ccma/icatHD.mp3"),                                      // curated stream: not repeated
		st("p4", "Pop 4", "https://p4.example/s"),
	}}
	got := ids(decodeStations(t, do(newRadioHandler(f, &testClock{t: t0}), featuredRadioURL+"&limit=50", "")))
	if len(got) != curatedSpan+3 {
		t.Fatalf("got %d stations %v, want %d curated and 3 popular", len(got), got, curatedSpan)
	}
	if got[0] != idRNE1 || got[12] != idEuskadi || got[15] != idExtrem || got[21] != idRAC105 {
		t.Errorf("curated order = %v", got[:curatedSpan])
	}
	if !idsEqual(got[curatedSpan:], []string{"p1", "p2", "p4"}) {
		t.Errorf("popular part = %v, want p1 p2 p4 (curated ids and streams removed, upstream order kept)", got[curatedSpan:])
	}
	if f.lastCountry != "ES" || f.lastLimit != 100 {
		t.Errorf("popular asked for %q %d, want ES 100", f.lastCountry, f.lastLimit)
	}
}

// T6: the national and regional stations of the curated Spain list are
// present, and no curated stream carries a token or session signature (those
// stop working, so they are left out of the list).
func TestRadioCuratedSpainListHasNationalAndRegionalStationsAndNoTokenedURLs(t *testing.T) {
	h := newRadioHandler(&fakeRadio{}, &testClock{t: t0})
	got := decodeStations(t, do(h, featuredRadioURL+"&limit=50", ""))
	if len(got) != curatedSpan {
		t.Fatalf("got %d stations, want the %d curated ones", len(got), curatedSpan)
	}
	names := map[string]bool{}
	for _, s := range got {
		names[s["name"].(string)] = true
		url := strings.ToLower(s["streamUrl"].(string))
		for _, marker := range []string{"token=", "hdnts=", "wmsauthsign=", "policy=", "signature=", "brightcove", "session"} {
			if strings.Contains(url, marker) {
				t.Errorf("%v: stream %s carries %q (tokened or session URL)", s["name"], url, marker)
			}
		}
	}
	for _, want := range []string{
		"RPA Asturias", "Onda Regional de Murcia", "La Radio Canaria",
		"RNE Radio 1", "RNE Radio 3", "RNE Radio Clásica", "RNE Radio 5", "RNE Ràdio 4",
		"Cadena SER", "COPE", "Onda Cero", "LOS40", "Cadena 100", "Rock FM", "Cadena Dial", "esRadio",
	} {
		if !names[want] {
			t.Errorf("curated list lacks %q", want)
		}
	}
}

// T14 (S3.2): a curated favicon is the broadcaster's own https logo, with
// the same bans as a stream URL (no userinfo, no token or session signature).
// The count is pinned: 24 of the 31 stations have a logo; the other seven
// (the five RNE stations, Gaztea, Radio Galega) have no square raster logo
// from the broadcaster. Raising it means a new checked logo, so update it.
func TestRadioCuratedFaviconsAreHTTPSWithoutUserInfoOrTokens(t *testing.T) {
	const wantWithFavicon = 24
	h := newRadioHandler(&fakeRadio{}, &testClock{t: t0})
	with := 0
	for _, s := range decodeStations(t, do(h, featuredRadioURL+"&limit=50", "")) {
		fav, ok := s["favicon"].(string)
		if !ok {
			continue
		}
		with++
		u, err := url.Parse(fav)
		if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil {
			t.Errorf("%v: favicon %q is not an https URL without userinfo", s["name"], fav)
		}
		low := strings.ToLower(fav)
		for _, marker := range []string{"token=", "hdnts=", "wmsauthsign=", "policy=", "signature=", "auth=", "brightcove", "session"} {
			if strings.Contains(low, marker) {
				t.Errorf("%v: favicon %s carries %q (tokened or session URL)", s["name"], fav, marker)
			}
		}
	}
	if with != wantWithFavicon {
		t.Errorf("%d curated stations have a favicon, want %d", with, wantWithFavicon)
	}
}

func TestRadioFeaturedMarksCuratedAndAcceptsLowerCaseCountry(t *testing.T) {
	f := &fakeRadio{popular: []radiobrowser.Station{st("p1", "Pop 1", "https://p1.example/s")}}
	got := decodeStations(t, do(newRadioHandler(f, &testClock{t: t0}), "/v1/radio/featured?country=es&limit=50", ""))
	if got[0]["curated"] != true || got[len(got)-1]["curated"] != false || got[0]["countryCode"] != "ES" {
		t.Errorf("curated flags / country wrong: first %v last %v", got[0], got[len(got)-1])
	}
}

func TestRadioFeaturedLanguageRanksTheAppLanguageFirstInEachPart(t *testing.T) {
	f := &fakeRadio{popular: []radiobrowser.Station{
		st("p-es", "Pop es", "https://a.example/s", "spanish"),
		st("p-en", "Pop en", "https://b.example/s", "english"),
		st("p-ca", "Pop ca", "https://c.example/s", "catalán"),
		st("p-none", "Pop none", "https://d.example/s"),
		st("p-ca2", "Pop ca2", "https://e.example/s", "ca", "es"),
	}}
	h := newRadioHandler(f, &testClock{t: t0})
	got := ids(decodeStations(t, do(h, featuredRadioURL+"&language=ca&limit=50", "")))
	// Curated Catalan stations first (file order), then the other curated ones, curated before popular.
	catalan := []string{idRAC1, "e96116b7-3018-47c4-98fb-178199bf8107", idRAC105, "8cb4d1a5-523d-11ea-be63-52543be04c81",
		"69bc7084-523c-11ea-be63-52543be04c81", "699b4a49-6917-11ea-b1cf-52543be04c81", "ba71845c-3ceb-4278-9bb7-7b2e3cc6bc41",
		"4a1441aa-9cf9-4d25-b642-e9598884e02b", "bace484c-0fa7-4e61-b513-eac88623e98c"}
	if !idsEqual(got[:len(catalan)], catalan) {
		t.Errorf("curated Catalan part = %v", got[:len(catalan)])
	}
	if got[len(catalan)] != idRNE1 {
		t.Errorf("first non-Catalan curated = %s, want RNE Radio 1 (file order: nationals first)", got[len(catalan)])
	}
	if !idsEqual(got[curatedSpan:], []string{"p-ca", "p-ca2", "p-es", "p-en", "p-none"}) {
		t.Errorf("popular part = %v, want Catalan first, then the rest in upstream order", got[curatedSpan:])
	}
	// No language: file order and upstream order untouched.
	got = ids(decodeStations(t, do(h, featuredRadioURL+"&limit=50", "")))
	if got[0] != idRNE1 || got[12] != idEuskadi || !idsEqual(got[curatedSpan:], []string{"p-es", "p-en", "p-ca", "p-none", "p-ca2"}) {
		t.Errorf("without language: %v", got)
	}
}

// S3.1: within each language the national stations come before the regional
// ones, so the app in Spanish starts with the Spanish national stations and
// the app in Catalan with the Catalan ones, most listened first.
func TestRadioFeaturedCuratedOrderNationalBeforeRegionalPerLanguage(t *testing.T) {
	h := newRadioHandler(&fakeRadio{}, &testClock{t: t0})
	names := func(url string) []string {
		var out []string
		for _, s := range decodeStations(t, do(h, url, "")) {
			out = append(out, s["name"].(string))
		}
		return out
	}
	nationals := []string{"RNE Radio 1", "RNE Radio 3", "RNE Radio Clásica", "RNE Radio 5", "Cadena SER", "COPE",
		"Onda Cero", "LOS40", "Cadena 100", "Rock FM", "Cadena Dial", "esRadio"}
	es := names(featuredRadioURL + "&language=es&limit=50")
	if len(es) != curatedSpan || !idsEqual(es[:len(nationals)], nationals) || es[len(nationals)] != "Radio Euskadi" {
		t.Errorf("language es starts with %v, want the Spanish nationals then Radio Euskadi", es[:len(nationals)+1])
	}
	ca := names(featuredRadioURL + "&language=ca&limit=50")
	if len(ca) != curatedSpan || !idsEqual(ca[:3], []string{"RAC1", "Catalunya Ràdio", "RAC105"}) {
		t.Errorf("language ca starts with %v, want RAC1, Catalunya Ràdio, RAC105", ca[:3])
	}
}

func TestRadioFeaturedEmptyIsEmptyArray(t *testing.T) {
	h := newRadioHandler(&fakeRadio{}, &testClock{t: t0})
	rec := do(h, "/v1/radio/featured?country=VA", "")
	if rec.Code != 200 || rec.Body.String() != "{\"stations\":[]}\n" {
		t.Errorf("got %d %s, want 200 {\"stations\":[]}", rec.Code, rec.Body)
	}
}

func TestRadioFeaturedLanguageNameRanksLikeTheCode(t *testing.T) {
	h := newRadioHandler(&fakeRadio{popular: []radiobrowser.Station{
		st("french", "French", "https://a.example/fr", "fr"),
		st("catalan", "Catalan", "https://a.example/ca", "ca"),
	}}, &testClock{t: t0})
	for _, lang := range []string{"ca", "catalan"} {
		rec := do(h, "/v1/radio/featured?country=FR&limit=1&language="+lang, "")
		if got := ids(decodeStations(t, rec)); !idsEqual(got, []string{"catalan"}) {
			t.Errorf("language=%s: %s, want catalan first", lang, rec.Body)
		}
	}
}

func TestRadioFeaturedForACountryWithoutCuratedStations(t *testing.T) {
	f := &fakeRadio{popular: []radiobrowser.Station{
		st("p1", "Pop 1", "https://a.example/s", "english"),
		st("p2", "Pop 2", "https://b.example/s", "french"),
		st("p3", "Pop 3", "https://c.example/s", "fr"),
	}}
	h := newRadioHandler(f, &testClock{t: t0})
	got := ids(decodeStations(t, do(h, "/v1/radio/featured?country=FR&language=fr&limit=2", "")))
	if !idsEqual(got, []string{"p2", "p3"}) || f.lastCountry != "FR" {
		t.Errorf("ids = %v country = %q, want the French ones first, trimmed to 2", got, f.lastCountry)
	}
}

func TestRadioFeaturedDoesNotAskUpstreamWhenCuratedFillsTheLimit(t *testing.T) {
	f := &fakeRadio{}
	got := ids(decodeStations(t, do(newRadioHandler(f, &testClock{t: t0}), featuredRadioURL+"&limit=5", "")))
	if len(got) != 5 || got[0] != idRNE1 {
		t.Errorf("ids = %v, want the first 5 curated", got)
	}
	if f.count("popular") != 0 {
		t.Error("popular stations were fetched although curated filled the limit")
	}
}

func TestRadioFeaturedPopularIsCachedPerCountryForEveryLanguageAndLimit(t *testing.T) {
	f := &fakeRadio{}
	h := newRadioHandler(f, &testClock{t: t0})
	for _, q := range []string{"&limit=50", "&limit=40&language=ca", "&limit=30&language=en"} {
		do(h, featuredRadioURL+q, "")
	}
	do(h, "/v1/radio/featured?country=FR", "")
	if f.count("popular") != 2 {
		t.Errorf("popular calls = %d, want 1 for ES and 1 for FR", f.count("popular"))
	}
}

func TestRadioFeaturedValidation(t *testing.T) {
	for name, target := range map[string]string{
		"no country":       "/v1/radio/featured",
		"blank country":    "/v1/radio/featured?country=",
		"country 3":        "/v1/radio/featured?country=ESP",
		"country repeated": "/v1/radio/featured?country=ES&country=FR",
		"language digits":  featuredRadioURL + "&language=1",
		"language repeat":  featuredRadioURL + "&language=ca&language=es",
		"limit zero":       featuredRadioURL + "&limit=0",
		"limit 51":         featuredRadioURL + "&limit=51",
		"limit repeated":   featuredRadioURL + "&limit=1&limit=2",
	} {
		t.Run(name, func(t *testing.T) {
			f := &fakeRadio{}
			rec := do(newRadioHandler(f, &testClock{t: t0}), target, "")
			if rec.Code != 400 || errorCode(t, rec) != "invalid_request" || f.count("popular") != 0 {
				t.Fatalf("status = %d: %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestRadioStationByID(t *testing.T) {
	uuid := "11111111-1111-4111-8111-111111111111"
	f := &fakeRadio{byID: map[string]*radiobrowser.Station{uuid: {
		ID: uuid, Name: "Radio Uno", StreamURL: "https://a.example/live", CountryCode: ptr("FR"), Languages: []string{"fr"}, Tags: []string{},
	}}}
	h := newRadioHandler(f, &testClock{t: t0})

	rec := do(h, "/v1/radio/stations/"+strings.ToUpper(uuid), "")
	want := `{"id":"` + uuid + `","name":"Radio Uno","streamUrl":"https://a.example/live","homepage":null,"favicon":null,"countryCode":"FR","languages":["fr"],"tags":[],"codec":null,"bitrate":null,"hls":false,"curated":false}`
	if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != want {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}

	// A curated station is answered without asking radio-browser.
	rec = do(h, "/v1/radio/stations/"+idRAC1, "")
	var got map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &got)
	if rec.Code != 200 || got["curated"] != true || got["name"] != "RAC1" || f.count("byid") != 1 {
		t.Fatalf("curated: status = %d body = %s byid calls = %d", rec.Code, rec.Body, f.count("byid"))
	}

	// Unknown: 404, and the miss is cached.
	unknown := "/v1/radio/stations/22222222-2222-4222-8222-222222222222"
	for i := 0; i < 2; i++ {
		if rec := do(h, unknown, ""); rec.Code != 404 || errorCode(t, rec) != "not_found" {
			t.Fatalf("unknown: status = %d body = %s", rec.Code, rec.Body)
		}
	}
	if f.count("byid") != 2 {
		t.Errorf("byid calls = %d, want 2 (one hit, one cached miss)", f.count("byid"))
	}
	if rec := do(h, "/v1/radio/stations/curated:no-such-station", ""); rec.Code != 404 || errorCode(t, rec) != "not_found" {
		t.Errorf("unknown curated id: status = %d", rec.Code)
	}
}

func TestRadioStationByIDValidation(t *testing.T) {
	for name, id := range map[string]string{
		"text":             "rac1",
		"short uuid":       "1111",
		"curated upper":    "curated:Rac1",
		"curated empty":    "curated:",
		"curated trailing": "curated:a-",
		"too long":         "curated:" + strings.Repeat("a", 80),
		"slash":            "a%2Fb",
	} {
		t.Run(name, func(t *testing.T) {
			f := &fakeRadio{}
			rec := do(newRadioHandler(f, &testClock{t: t0}), "/v1/radio/stations/"+id, "")
			if rec.Code != 400 || errorCode(t, rec) != "invalid_request" || f.count("byid") != 0 {
				t.Fatalf("status = %d: %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestRadioWithoutSourceAnswers503(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithClock((&testClock{t: t0}).now))
	for _, target := range []string{searchRadioURL, featuredRadioURL, stationRadioURL} {
		rec := do(h, target, "")
		if rec.Code != 503 || errorCode(t, rec) != "radio_unavailable" {
			t.Errorf("%s: status = %d body = %s", target, rec.Code, rec.Body)
		}
	}
}

func TestRadioDisabledAnswers503EvenForACuratedStationDetail(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithClock((&testClock{t: t0}).now))
	for _, id := range []string{idRAC1, "curated:no-such-station"} {
		rec := do(h, "/v1/radio/stations/"+id, "")
		want := "{\"error\":{\"code\":\"radio_unavailable\",\"message\":\"radio is not available on this server\"}}\n"
		if rec.Code != 503 || rec.Body.String() != want {
			t.Errorf("%s: %d %s, want 503 radio_unavailable", id, rec.Code, rec.Body)
		}
	}
}

func TestRadioSearchFailsOverWhenUpstreamAnswersANonArray(t *testing.T) {
	for _, first := range []string{"{}", "null"} {
		t.Run(first, func(t *testing.T) {
			var firstCalls, nextCalls atomic.Int32
			bad := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				firstCalls.Add(1)
				_, _ = w.Write([]byte(first))
			}))
			defer bad.Close()
			good := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				nextCalls.Add(1)
				q := r.URL.Query()
				if r.URL.Path != "/json/stations/search" || q.Get("name") != "Jazzy FM" || q.Get("countrycode") != "US" ||
					q.Get("language") != "english" || q.Get("tag") != "jazz" {
					t.Errorf("unexpected upstream %s %s", r.Method, r.URL)
				}
				_, _ = w.Write([]byte(`[{"stationuuid":"11111111-1111-4111-8111-111111111111","name":"Jazzy FM","url":"https://a.example/live","countrycode":"US","lastcheckok":1}]`))
			}))
			defer good.Close()
			h := newRadioHandler(radiobrowser.New(radiobrowser.WithBaseURLs(bad.URL, good.URL)), &testClock{t: t0})
			for _, q := range []string{"Jazzy+FM", "jazzy+++FM"} { // the second is a cache hit
				rec := do(h, "/v1/radio/search?q="+q+"&country=us&language=en&tag=jazz&limit=1", "")
				if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"name":"Jazzy FM"`) {
					t.Errorf("response: %d %s", rec.Code, rec.Body)
				}
			}
			if firstCalls.Load() != 1 || nextCalls.Load() != 1 {
				t.Errorf("upstream calls: first=%d next=%d, want 1 and 1 (answer cached once)", firstCalls.Load(), nextCalls.Load())
			}
		})
	}
}

func TestRadioFailureIs503AndNotCached(t *testing.T) {
	for name, target := range map[string]string{"search": searchRadioURL, "featured": "/v1/radio/featured?country=FR", "station": stationRadioURL} {
		t.Run(name, func(t *testing.T) {
			f := &fakeRadio{err: context.DeadlineExceeded}
			h := newRadioHandler(f, &testClock{t: t0})
			for i := 0; i < 2; i++ {
				if rec := do(h, target, ""); rec.Code != 503 || errorCode(t, rec) != "radio_upstream_failed" {
					t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
				}
			}
			f.setErr(nil)
			if rec := do(h, target, ""); rec.Code == 503 {
				t.Errorf("after recovery: still %d (a failure was cached)", rec.Code)
			}
		})
	}
}

func TestRadioServesExpiredAnswerStaleThenBacksOff(t *testing.T) {
	f := &fakeRadio{popular: []radiobrowser.Station{st("p1", "Pop 1", "https://a.example/s")}}
	clock := &testClock{t: t0}
	logger, logs := newSyncLogger()
	h := newRadioHandler(f, clock, httpapi.WithLogger(logger))
	target := "/v1/radio/featured?country=FR"
	do(h, target, "")
	clock.advance(2 * time.Hour)
	f.setErr(context.DeadlineExceeded)
	rec := do(h, target, "")
	if rec.Code != 200 || rec.Header().Get("X-Cache") != "stale" || len(decodeStations(t, rec)) != 1 {
		t.Fatalf("status = %d X-Cache = %q body = %s", rec.Code, rec.Header().Get("X-Cache"), rec.Body)
	}
	eventually(t, "failed refresh", func() bool { return logs.count("radio upstream failed") == 1 })
	if f.count("popular") != 2 {
		t.Fatalf("calls = %d, want 2", f.count("popular"))
	}
	clock.advance(59 * time.Second)
	do(h, target, "")
	time.Sleep(20 * time.Millisecond)
	if f.count("popular") != 2 {
		t.Errorf("refetched %d times inside the 60 s backoff", f.count("popular"))
	}
	clock.advance(time.Second)
	do(h, target, "")
	eventually(t, "refetch after backoff", func() bool { return f.count("popular") == 3 })
	if !strings.Contains(logs.String(), "endpoint=radio-popular") || !strings.Contains(logs.String(), "reason=timeout") {
		t.Errorf("log = %s", logs)
	}
}

func TestRadioFailureLogHasOnlyEndpointAndCategory(t *testing.T) {
	f := &fakeRadio{err: context.DeadlineExceeded}
	logger, logs := newSyncLogger()
	h := newRadioHandler(f, &testClock{t: t0}, httpapi.WithLogger(logger))
	do(h, "/v1/radio/search?q=SecretStation&country=ES", "")
	eventually(t, "log line", func() bool { return logs.count("radio upstream failed") == 1 })
	if strings.Contains(logs.String(), "SecretStation") || !strings.Contains(logs.String(), "endpoint=radio-search") {
		t.Errorf("log = %s", logs)
	}
}

func TestRadioDoesNotWaitWhenEveryFetchSlotIsBusyAndKeepsItsOwnSlots(t *testing.T) {
	f := &fakeRadio{}
	d := &fakeDiscoverer{}
	clock := &testClock{t: t0}
	h := newDiscoverHandler(d, clock, httpapi.WithRadio(f), httpapi.WithRateLimit(1000, time.Minute))
	f.setGate(make(chan struct{}))
	codes := make(chan int, 10)
	for i := 0; i < 8; i++ {
		q := "/v1/radio/search?q=fill" + strconv.Itoa(i)
		go func() { codes <- do(h, q, "").Code }()
	}
	eventually(t, "slots to fill", func() bool { return f.count("search") == 8 })
	if rec := do(h, "/v1/radio/search?q=over", ""); rec.Code != 503 || errorCode(t, rec) != "radio_upstream_failed" {
		t.Errorf("busy: status = %d body = %s", rec.Code, rec.Body)
	}
	if f.count("search") != 8 {
		t.Error("a request with no free slot reached upstream")
	}
	if rec := do(h, trendingURL, ""); rec.Code != 200 {
		t.Errorf("discover while radio is busy: status = %d", rec.Code)
	}
	close(f.gate)
	for i := 0; i < 8; i++ {
		<-codes
	}
}

func TestRadioHasItsOwnRateLimit(t *testing.T) {
	f := &fakeRadio{}
	h := httpapi.NewHandler(httpapi.WithRadio(f), httpapi.WithDiscoverer(&fakeDiscoverer{}), httpapi.WithClock((&testClock{t: t0}).now), httpapi.WithRateLimit(2, time.Minute))
	do(h, searchRadioURL, "")
	do(h, featuredRadioURL, "")
	rec := do(h, stationRadioURL, "")
	if rec.Code != 429 || errorCode(t, rec) != "rate_limited" || rec.Header().Get("Retry-After") == "" {
		t.Fatalf("third radio request: status = %d body = %s", rec.Code, rec.Body)
	}
	if rec := do(h, trendingURL, ""); rec.Code != 200 {
		t.Errorf("discover shares the radio budget: status = %d", rec.Code)
	}
}

func TestRadioRequiresTheAppToken(t *testing.T) {
	h := httpapi.NewHandler(httpapi.WithRadio(&fakeRadio{}), httpapi.WithAppToken("tok"), httpapi.WithClock((&testClock{t: t0}).now))
	for _, target := range []string{searchRadioURL, featuredRadioURL, stationRadioURL, "/v1/radio/stations/" + idRAC1} {
		if rec := do(h, target, ""); rec.Code != 401 || errorCode(t, rec) != "unauthorized" {
			t.Errorf("%s without token: status = %d", target, rec.Code)
		}
		req := httptest.NewRequest(http.MethodGet, target, nil)
		req.Header.Set("X-App-Token", "tok")
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code == 401 {
			t.Errorf("%s with token: status = %d", target, rec.Code)
		}
	}
}

// Podcast Index's endpoints keep working next to the radio ones.
func TestDiscoverStillAnswersWithRadioEnabled(t *testing.T) {
	d := &fakeDiscoverer{trending: []podcastindex.DiscoverPodcast{{FeedURL: "https://a/feed", Title: "A", Categories: []podcastindex.Category{}}}}
	h := newDiscoverHandler(d, &testClock{t: t0}, httpapi.WithRadio(&fakeRadio{}))
	if rec := do(h, trendingURL, ""); rec.Code != 200 || !strings.Contains(rec.Body.String(), `"title":"A"`) {
		t.Fatalf("status = %d body = %s", rec.Code, rec.Body)
	}
}

// End to end with the real radio-browser client: failover to the second
// server, and nothing but read endpoints of /json/stations is ever called.
func TestRadioEndToEndFailsOverAndNeverReportsListens(t *testing.T) {
	var mu sync.Mutex
	var paths []string
	record := func(h http.HandlerFunc) *httptest.Server {
		return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			mu.Lock()
			paths = append(paths, r.URL.Path)
			mu.Unlock()
			h(w, r)
		}))
	}
	broken := record(func(w http.ResponseWriter, _ *http.Request) { http.Error(w, "down", 500) })
	defer broken.Close()
	good := record(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`[{"stationuuid":"33333333-3333-4333-8333-333333333333","name":"Pop FR","url_resolved":"https://fr.example/s",
		 "countrycode":"FR","languagecodes":"fr","lastcheckok":1,"hls":0,"bitrate":0,"codec":"MP3","favicon":"http://insecure.example/l.png"},
		 {"stationuuid":"44444444-4444-4444-8444-444444444444","name":"Dead","url_resolved":"https://dead.example/s","lastcheckok":0}]`))
	})
	defer good.Close()
	client := radiobrowser.New(radiobrowser.WithBaseURLs(broken.URL, good.URL), radiobrowser.WithUserAgent("BlackholeCast-Server/test"))
	h := newRadioHandler(client, &testClock{t: t0})
	got := decodeStations(t, do(h, "/v1/radio/featured?country=FR", ""))
	if len(got) != 1 || got[0]["name"] != "Pop FR" || got[0]["favicon"] != nil || got[0]["codec"] != "MP3" || got[0]["bitrate"] != nil {
		t.Fatalf("stations = %v", got)
	}
	if rec := do(h, "/v1/radio/search?q=pop", ""); rec.Code != 200 {
		t.Fatalf("search: status = %d", rec.Code)
	}
	if rec := do(h, "/v1/radio/stations/33333333-3333-4333-8333-333333333333", ""); rec.Code != 200 {
		t.Fatalf("station: status = %d", rec.Code)
	}
	mu.Lock()
	defer mu.Unlock()
	sawBroken := false
	for _, p := range paths {
		if !strings.HasPrefix(p, "/json/stations/search") && !strings.HasPrefix(p, "/json/stations/byuuid/") {
			t.Errorf("unexpected upstream path %s (click and vote endpoints must never be called)", p)
		}
		sawBroken = sawBroken || p == "/json/stations/search"
	}
	if !sawBroken {
		t.Error("the broken server was never tried first")
	}
}
