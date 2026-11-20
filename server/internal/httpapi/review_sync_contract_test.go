package httpapi_test

import (
	"fmt"
	"strings"
	"testing"
)

func TestReviewSyncRequestContract(t *testing.T) {
	e := newEnv(t)
	tok := bearer(e.signIn("review@example.com", "review").AccessToken)
	call := func(body string) (int, string) {
		r := e.call("POST", "/v1/sync", body, tok)
		return r.Code, r.Body.String()
	}
	const item = `{"feed_url":"https://example.test/feed?token=sample","title":"original","added_at":0,"removed":false,"updated_at":1,"device_id":"d"}`
	for _, tt := range []struct{ name, body string }{
		{"root null", `null`},
		{"changes null", `{"changes":null}`},
		{"list null", `{"changes":{"subscriptions":[` + item + `],"settings":null}}`},
		{"basic-auth userinfo", `{"changes":{"subscriptions":[` + strings.Replace(item, "https://example.test/", "https://example-user:example-password@example.test/", 1) + `]}}`},
		{"NUL title", `{"changes":{"subscriptions":[` + strings.Replace(item, "original", `original\u0000`, 1) + `]}}`},
		{"fractional skip", fmt.Sprintf(`{"changes":{"subscriptions":[%s],"settings":[{"key":"skip_back_seconds","value":15.0000000000000001,"updated_at":1,"device_id":"d"}]}}`, item)},
		{"speed below minimum", fmt.Sprintf(`{"changes":{"subscriptions":[%s],"settings":[{"key":"playback_speed","value":0.49999999999999999,"updated_at":1,"device_id":"d"}]}}`, item)},
	} {
		t.Run(tt.name, func(t *testing.T) {
			_, before := call(`{}`)
			status, body := call(tt.body)
			if status != 400 || !strings.Contains(body, `"code":"invalid_request"`) {
				t.Errorf("want 400 invalid_request, got %d %s", status, body)
			}
			_, after := call(`{}`)
			if before != after {
				t.Errorf("refused request changed state:\nbefore %s\nafter %s", before, after)
			}
		})
	}
	t.Run("unknown fields are ignored case sensitively", func(t *testing.T) {
		withExtras := strings.Replace(item, `"title":"original"`, `"title":"original","TITLE":"shadow","new_field":true`, 1)
		withExtras = strings.Replace(withExtras, `"updated_at":1`, `"updated_at":2`, 1)
		status, body := call(`{"extra":"ignored","changes":{"subscriptions":[` + withExtras + `]}}`)
		if status != 200 || strings.Contains(body, `"title":"shadow"`) || !strings.Contains(body, `"title":"original"`) ||
			!strings.Contains(body, `https://example.test/feed?token=sample`) || strings.Contains(body, `"new_field"`) {
			t.Errorf("want original title and private token untouched, got %d %s", status, body)
		}
	})
}
