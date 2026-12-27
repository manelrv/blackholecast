package store

import (
	"context"
	"strings"
	"testing"
)

// S8 of odd/tasks/build-22.md: the pull filters rows in SQL (before the page is
// cut) and the queue in Go; both must say the same for every guid, the
// Unicode look-alikes of the scheme included.
func TestGUIDUserInfoSQLAgreesWithGo(t *testing.T) {
	p := openSchema(t)
	long := strings.Repeat("u", 65536)
	for _, guid := range []string{
		"https://token@media.example/e",
		"HTTPS://u:p%40x@[2001:db8::1]:8443/e",
		"https://[2001:db8::1]:8443/e",
		"http://a%40b:pw@media.example:8080/e",
		"https://a%40media.example/e",
		"https://media.example:8080/a@b",
		"https://media.example?email=a@b",
		"https://media.example#id@here",
		" https://u:p@media.example/e",
		"https://u:some password@media.example/e",
		"https://@media.example/e",
		"a@b",
		"",
		"https://" + long + "@media.example/e",
		"https://media.example/" + long,
		"http\u017f://u:p@media.example/e",
		"https\u017f://u:p@media.example/e",
		"ht\u212atp://u:p@media.example/e",
		"hTtPs://x@media.example/e",
	} {
		var kept bool
		err := p.pool.QueryRow(context.Background(),
			"SELECT count(*) = 1 FROM (SELECT $1::text AS guid) g WHERE true"+withoutCredentials, guid).Scan(&kept)
		if err != nil {
			t.Fatal(err)
		}
		if kept == GUIDHasUserInfo(guid) {
			t.Errorf("%.40q: SQL keeps it = %v, Go says credentials = %v", guid, kept, GUIDHasUserInfo(guid))
		}
	}
}
