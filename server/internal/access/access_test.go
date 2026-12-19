package access_test

import (
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"blackholecast/server/internal/access"
)

const (
	aud = "aud-tag-123"
	now = int64(1_800_000_000)
)

var t0 = time.Unix(now, 0)

type clock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *clock) now() time.Time { c.mu.Lock(); defer c.mu.Unlock(); return c.t }
func (c *clock) advance(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

func newKey(t *testing.T) *rsa.PrivateKey {
	t.Helper()
	k, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	return k
}

func b64(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }

// jwks is a fake Cloudflare certs endpoint.
type jwks struct {
	*httptest.Server
	mu   sync.Mutex
	keys map[string]*rsa.PrivateKey
	hits int
	fail bool
}

func newJWKS(t *testing.T, keys map[string]*rsa.PrivateKey) *jwks {
	j := &jwks{keys: keys}
	j.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		j.mu.Lock()
		defer j.mu.Unlock()
		j.hits++
		if r.URL.Path != "/cdn-cgi/access/certs" || j.fail {
			http.Error(w, "no", 500)
			return
		}
		var out struct {
			Keys []map[string]string `json:"keys"`
		}
		for kid, k := range j.keys {
			out.Keys = append(out.Keys, map[string]string{
				"kid": kid, "kty": "RSA", "alg": "RS256", "use": "sig",
				"n": b64(k.N.Bytes()), "e": b64(big.NewInt(int64(k.E)).Bytes()),
			})
		}
		json.NewEncoder(w).Encode(out)
	}))
	t.Cleanup(j.Close)
	return j
}

func (j *jwks) set(keys map[string]*rsa.PrivateKey) { j.mu.Lock(); j.keys = keys; j.mu.Unlock() }
func (j *jwks) count() int                          { j.mu.Lock(); defer j.mu.Unlock(); return j.hits }

func sign(t *testing.T, k *rsa.PrivateKey, header, claims map[string]any) string {
	t.Helper()
	h, _ := json.Marshal(header)
	c, _ := json.Marshal(claims)
	in := b64(h) + "." + b64(c)
	sum := sha256.Sum256([]byte(in))
	sig, err := rsa.SignPKCS1v15(rand.Reader, k, crypto.SHA256, sum[:])
	if err != nil {
		t.Fatal(err)
	}
	return in + "." + b64(sig)
}

type env struct {
	srv *jwks
	key *rsa.PrivateKey
	clk *clock
	v   *access.Verifier
}

func newEnv(t *testing.T, emails ...string) *env {
	t.Helper()
	key := newKey(t)
	srv := newJWKS(t, map[string]*rsa.PrivateKey{"k1": key})
	clk := &clock{t: t0}
	v, err := access.NewVerifier(access.Config{
		TeamDomain: srv.URL, Audience: aud, Emails: emails, Now: clk.now, MinRefresh: time.Minute,
	})
	if err != nil {
		t.Fatal(err)
	}
	return &env{srv: srv, key: key, clk: clk, v: v}
}

func (e *env) claims(over map[string]any) map[string]any {
	c := map[string]any{
		"iss": e.srv.URL, "aud": []string{aud}, "exp": now + 3600, "nbf": now - 60, "iat": now - 60,
		"email": "maintainer@example.com", "sub": "user-1", "type": "app",
	}
	for k, v := range over {
		if v == nil {
			delete(c, k)
		} else {
			c[k] = v
		}
	}
	return c
}

func (e *env) token(t *testing.T, over map[string]any) string {
	t.Helper()
	return sign(t, e.key, map[string]any{"alg": "RS256", "kid": "k1", "typ": "JWT"}, e.claims(over))
}

func TestVerifyValid(t *testing.T) {
	e := newEnv(t)
	id, err := e.v.Verify(context.Background(), e.token(t, nil))
	if err != nil {
		t.Fatal(err)
	}
	if id.Email != "maintainer@example.com" || id.Subject != "user-1" {
		t.Fatalf("identity = %+v", id)
	}
}

func TestVerifyAudAsString(t *testing.T) {
	e := newEnv(t)
	if _, err := e.v.Verify(context.Background(), e.token(t, map[string]any{"aud": aud})); err != nil {
		t.Fatal(err)
	}
}

func TestVerifyRefuses(t *testing.T) {
	e := newEnv(t, "Maintainer@Example.com")
	other := newKey(t)
	good := map[string]any{"alg": "RS256", "kid": "k1"}
	for name, tok := range map[string]string{
		"bad signature":   sign(t, other, good, e.claims(nil)),
		"wrong aud":       e.token(t, map[string]any{"aud": []string{"someone-else"}}),
		"no aud":          e.token(t, map[string]any{"aud": nil}),
		"wrong iss":       e.token(t, map[string]any{"iss": "https://evil.cloudflareaccess.com"}),
		"expired":         e.token(t, map[string]any{"exp": now - 3600}),
		"no exp":          e.token(t, map[string]any{"exp": nil}),
		"not yet valid":   e.token(t, map[string]any{"nbf": now + 3600}),
		"no email":        e.token(t, map[string]any{"email": nil}),
		"not allowlisted": e.token(t, map[string]any{"email": "intruder@example.com"}),
		"alg none":        sign(t, e.key, map[string]any{"alg": "none", "kid": "k1"}, e.claims(nil)),
		"alg HS256":       sign(t, e.key, map[string]any{"alg": "HS256", "kid": "k1"}, e.claims(nil)),
		"no kid":          sign(t, e.key, map[string]any{"alg": "RS256"}, e.claims(nil)),
		"empty":           "",
		"garbage":         "a.b.c",
		"two parts":       "a.b",
		"four parts":      e.token(t, nil) + ".x",
		"unsigned":        strings.Join(strings.Split(e.token(t, nil), ".")[:2], ".") + ".",
	} {
		if _, err := e.v.Verify(context.Background(), tok); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestVerifyAllowlistIsCaseInsensitive(t *testing.T) {
	e := newEnv(t, "MAINTAINER@example.com")
	if _, err := e.v.Verify(context.Background(), e.token(t, nil)); err != nil {
		t.Fatal(err)
	}
}

func TestVerifyLeeway(t *testing.T) {
	e := newEnv(t)
	// Just expired and just not yet valid are inside the small leeway.
	if _, err := e.v.Verify(context.Background(), e.token(t, map[string]any{"exp": now - 10, "nbf": now + 10})); err != nil {
		t.Fatalf("inside leeway: %v", err)
	}
	if _, err := e.v.Verify(context.Background(), e.token(t, map[string]any{"exp": now - 600})); err == nil {
		t.Fatal("expired beyond leeway accepted")
	}
}

func TestUnknownKidRefreshesOnce(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	if _, err := e.v.Verify(ctx, e.token(t, nil)); err != nil {
		t.Fatal(err)
	}
	if e.srv.count() != 1 {
		t.Fatalf("hits after first verify = %d, want 1 (cached afterwards)", e.srv.count())
	}
	if _, err := e.v.Verify(ctx, e.token(t, nil)); err != nil || e.srv.count() != 1 {
		t.Fatalf("known kid must not refetch: hits %d, %v", e.srv.count(), err)
	}
	// Cloudflare rotates: a new key appears.
	k2 := newKey(t)
	e.srv.set(map[string]*rsa.PrivateKey{"k1": e.key, "k2": k2})
	e.clk.advance(2 * time.Minute)
	tok := sign(t, k2, map[string]any{"alg": "RS256", "kid": "k2"}, e.claims(nil))
	if _, err := e.v.Verify(ctx, tok); err != nil {
		t.Fatalf("rotated key refused: %v", err)
	}
	if e.srv.count() != 2 {
		t.Fatalf("hits = %d, want 2 (one refresh)", e.srv.count())
	}
}

func TestUnknownKidRefreshIsRateLimited(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	e.v.Verify(ctx, e.token(t, nil)) // loads the keys
	bogus := sign(t, newKey(t), map[string]any{"alg": "RS256", "kid": "nope"}, e.claims(nil))
	e.clk.advance(2 * time.Minute)
	for i := 0; i < 5; i++ {
		if _, err := e.v.Verify(ctx, bogus); err == nil {
			t.Fatal("bogus kid accepted")
		}
	}
	if e.srv.count() != 2 {
		t.Fatalf("hits = %d, want 2: five unknown kids cost one refresh", e.srv.count())
	}
	e.clk.advance(2 * time.Minute)
	e.v.Verify(ctx, bogus)
	if e.srv.count() != 3 {
		t.Fatalf("hits = %d, want 3 after the limit passed", e.srv.count())
	}
}

func TestJWKSFailureKeepsKeysAndRefuses(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	if _, err := e.v.Verify(ctx, e.token(t, nil)); err != nil {
		t.Fatal(err)
	}
	e.srv.mu.Lock()
	e.srv.fail = true
	e.srv.mu.Unlock()
	e.clk.advance(2 * time.Minute)
	bogus := sign(t, newKey(t), map[string]any{"alg": "RS256", "kid": "nope"}, e.claims(nil))
	if _, err := e.v.Verify(ctx, bogus); err == nil {
		t.Fatal("accepted")
	}
	if _, err := e.v.Verify(ctx, e.token(t, nil)); err != nil {
		t.Fatalf("known key must survive a failed refresh: %v", err)
	}
}

func TestJWKSUnreachableRefuses(t *testing.T) {
	e := newEnv(t)
	e.srv.Close()
	if _, err := e.v.Verify(context.Background(), e.token(t, nil)); err == nil {
		t.Fatal("accepted without keys")
	}
}

func TestNewVerifierNeedsEverything(t *testing.T) {
	for name, c := range map[string]access.Config{
		"no domain":   {Audience: aud},
		"no audience": {TeamDomain: "https://team.cloudflareaccess.com"},
	} {
		if _, err := access.NewVerifier(c); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}
