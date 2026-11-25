package httpapi

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"strings"
	"testing"

	"blackholecast/server/internal/store"
)

func TestHasDuplicateMemberNamesAtEveryLevel(t *testing.T) {
	for raw, want := range map[string]bool{
		`{"a":1,"b":2}`:                       false,
		`{"a":1,"a":2}`:                       true,
		`{"a":{"b":1,"b":2}}`:                 true,
		`{"a":[{"b":1},{"b":2}]}`:             false,
		`{"a":[{"b":1,"b":2}]}`:               true,
		`{"a":{"b":1},"c":{"b":1}}`:           false,
		`{"a":[[{"x":1,"y":{"z":1,"z":1}}]]}`: true,
		`[1,2]`:                               false,
	} {
		if got := hasDuplicateMemberNames([]byte(raw)); got != want {
			t.Errorf("hasDuplicateMemberNames(%s) = %v, want %v", raw, got, want)
		}
	}
}

// A stored definition that does not parse is returned as stored; only the
// operation name is logged, never a value of the definition.
func TestStoredSmartListDefinitionThatFailsParsingIsLoggedByOperationOnly(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logs, &slog.HandlerOptions{Level: slog.LevelDebug}))
	stored := `{"sort":"s3cr3t-value","podcasts":["https://leak.example/feed"]}`
	res := store.SyncResult{Changes: []store.SyncChange{{Seq: 1, SmartList: &store.SyncSmartList{
		ID: "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10", Name: "Private name", Colour: "sky", Definition: json.RawMessage(stored)}}}}
	out := toSyncResponse(res, 1, logger)
	if got := string(out.Changes.SmartList[0].Definition); got != stored {
		t.Errorf("definition = %s, want it as stored", got)
	}
	l := logs.String()
	if !strings.Contains(l, "op=smart_list_definition") {
		t.Errorf("log = %q, want the operation name", l)
	}
	for _, leak := range []string{"s3cr3t", "leak.example", "Private name", "podcasts", "0b9d6f1e"} {
		if strings.Contains(l, leak) {
			t.Errorf("log %q leaks %q", l, leak)
		}
	}
}
