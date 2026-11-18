package httpapi_test

import (
	"encoding/json"
	"os"
	"reflect"
	"testing"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/podcastindex"
)

// The Dart tests decode the same fixture into the generated models, pinning
// the contract across both languages.
const searchFixture = "../../../app/test/fixtures/api/search_response.json"

func TestHandlerOutputEqualsSharedFixture(t *testing.T) {
	raw, err := os.ReadFile(searchFixture)
	if err != nil {
		t.Fatal(err)
	}
	var want struct {
		Results []struct {
			FeedURL      string  `json:"feedUrl"`
			Title        string  `json:"title"`
			Author       *string `json:"author"`
			ImageURL     *string `json:"imageUrl"`
			Description  *string `json:"description"`
			EpisodeCount *int    `json:"episodeCount"`
			Language     *string `json:"language"`
		} `json:"results"`
	}
	if err := json.Unmarshal(raw, &want); err != nil {
		t.Fatal(err)
	}
	var in []podcastindex.Podcast
	full, nulls := false, false
	for _, r := range want.Results {
		in = append(in, podcastindex.Podcast{FeedURL: r.FeedURL, Title: r.Title, Author: r.Author,
			ImageURL: r.ImageURL, Description: r.Description, EpisodeCount: r.EpisodeCount, Language: r.Language})
		if r.Author != nil && r.ImageURL != nil && r.Description != nil && r.EpisodeCount != nil && r.Language != nil {
			full = true
		}
		if r.Author == nil && r.ImageURL == nil && r.Description == nil && r.EpisodeCount == nil && r.Language == nil {
			nulls = true
		}
	}
	if !full || !nulls {
		t.Fatal("fixture must hold one all-non-null result and one all-null optional result")
	}

	rec := do(httpapi.NewHandler(httpapi.WithSearcher(&fakeSearcher{results: in})), "/v1/search/podcasts?q=x", "")
	if rec.Code != 200 {
		t.Fatalf("status = %d", rec.Code)
	}
	var got, wantAny any
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(raw, &wantAny); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got, wantAny) {
		t.Fatalf("handler JSON differs from fixture\n got: %s\nwant: %s", rec.Body.String(), raw)
	}
}

// Every optional field value in the fixture is distinct, so swapping two
// fields in the handler mapping changes the output.
func TestFixtureValuesAreDistinct(t *testing.T) {
	raw, _ := os.ReadFile(searchFixture)
	var f struct{ Results []map[string]any }
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	seen := map[any]string{}
	for k, v := range f.Results[0] {
		if prev, dup := seen[v]; dup {
			t.Errorf("fields %s and %s share value %v", prev, k, v)
		}
		seen[v] = k
	}
}
