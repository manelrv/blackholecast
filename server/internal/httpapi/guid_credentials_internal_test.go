package httpapi

import (
	"strings"
	"testing"
)

// S8 of odd/tasks/build-22.md: which GUIDs embed credentials. The same table is
// in app/test/domain/guid_credentials_test.dart: Dart and Go must agree on
// every input. The scheme is matched in ASCII only.
func TestGUIDHasUserInfoTable(t *testing.T) {
	long := strings.Repeat("u", 65536)
	for _, c := range []struct {
		name string
		guid string
		want bool
	}{
		{"user-token", "https://token@media.example/e", true},
		{"ipv6-port", "HTTPS://u:p%40x@[2001:db8::1]:8443/e", true},
		{"ipv6-clean", "https://[2001:db8::1]:8443/e", false},
		{"encoded-username", "http://a%40b:pw@media.example:8080/e", true},
		{"encoded-delimiter", "https://a%40media.example/e", false},
		{"path-at", "https://media.example:8080/a@b", false},
		{"query-at", "https://media.example?email=a@b", false},
		{"fragment-at", "https://media.example#id@here", false},
		{"lead-space-raw", " https://u:p@media.example/e", false},
		{"authority-space-raw", "https://u:some password@media.example/e", true},
		{"empty-userinfo-raw", "https://@media.example/e", true},
		{"plain-id", "a@b", false},
		{"empty", "", false},
		{"long-auth", "https://" + long + "@media.example/e", true},
		{"long-no-auth", "https://media.example/" + long, false},
		{"unicode-non-http", "http\u017f://u:p@media.example/e", false},
		{"unicode-non-https", "https\u017f://u:p@media.example/e", false},
		{"unicode-kelvin", "ht\u212atp://u:p@media.example/e", false},
	} {
		if got := guidHasUserInfo(c.guid); got != c.want {
			t.Errorf("%s: guidHasUserInfo = %v, want %v", c.name, got, c.want)
		}
	}
}
