package radiobrowser_test

import (
	"net/url"
	"testing"
)

func mustQuery(t *testing.T, requestURI string) url.Values {
	t.Helper()
	u, err := url.Parse(requestURI)
	if err != nil {
		t.Fatal(err)
	}
	return u.Query()
}
