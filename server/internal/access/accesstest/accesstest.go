// Package accesstest is a fake Cloudflare Access for tests: a team domain that
// serves a test RSA key as its keys document, and tokens signed with it.
package accesstest

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"blackholecast/server/internal/access"
)

// Audience is the AUD tag the fake application has.
const Audience = "test-aud-tag"

// Issuer is the fake team.
type Issuer struct {
	URL string // the team domain (a local test server)
	key *rsa.PrivateKey
	iat int64 // fixed, so every token of this issuer is one login (the CSRF token follows iat)
}

// New starts the fake team; it stops with the test.
func New(t testing.TB) *Issuer {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/cdn-cgi/access/certs" {
			http.NotFound(w, r)
			return
		}
		json.NewEncoder(w).Encode(map[string]any{"keys": []map[string]string{{
			"kid": "test-kid", "kty": "RSA", "alg": "RS256", "use": "sig",
			"n": b64(key.N.Bytes()), "e": b64(big.NewInt(int64(key.E)).Bytes()),
		}}})
	}))
	t.Cleanup(srv.Close)
	return &Issuer{URL: srv.URL, key: key, iat: time.Now().Unix() - 5}
}

// Verifier returns a Verifier for this team and audience.
func (i *Issuer) Verifier(t testing.TB, emails ...string) *access.Verifier {
	t.Helper()
	v, err := access.NewVerifier(access.Config{TeamDomain: i.URL, Audience: Audience, Emails: emails})
	if err != nil {
		t.Fatal(err)
	}
	return v
}

// Token returns a valid token for email and subject, good for an hour.
func (i *Issuer) Token(t testing.TB, email, sub string) string {
	t.Helper()
	now := time.Now().Unix()
	h, _ := json.Marshal(map[string]any{"alg": "RS256", "kid": "test-kid", "typ": "JWT"})
	c, _ := json.Marshal(map[string]any{
		"iss": i.URL, "aud": []string{Audience}, "exp": now + 3600, "nbf": i.iat, "iat": i.iat,
		"email": email, "sub": sub, "type": "app",
	})
	in := b64(h) + "." + b64(c)
	sum := sha256.Sum256([]byte(in))
	sig, err := rsa.SignPKCS1v15(rand.Reader, i.key, crypto.SHA256, sum[:])
	if err != nil {
		t.Fatal(err)
	}
	return in + "." + b64(sig)
}

func b64(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }
