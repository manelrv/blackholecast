// Package access verifies Cloudflare Access JWTs (the backoffice has no users
// of its own, S4 of odd/tasks/announcements.md): the RS256 signature against
// the team's published keys, the audience, the issuer and the time claims. It
// uses only the standard library.
package access

import (
	"context"
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"math/big"
	"net/http"
	"strings"
	"sync"
	"time"
)

// Header is the header Cloudflare adds to every request it proxies to an
// Access application.
const Header = "Cf-Access-Jwt-Assertion"

const (
	leeway         = time.Minute
	fetchTimeout   = 5 * time.Second
	maxJWKSBytes   = 1 << 20
	maxTokenBytes  = 8 << 10
	minKeyBits     = 2048
	defaultRefresh = time.Minute
)

// ErrInvalid is returned for every token that is not accepted. It carries no
// detail on purpose: the caller answers 403 without saying why.
var ErrInvalid = errors.New("access: token not accepted")

// Config says whose tokens are accepted.
type Config struct {
	TeamDomain string   // https://<team>.cloudflareaccess.com, the issuer and the keys' host
	Audience   string   // the Access application's AUD tag
	Emails     []string // optional allowlist (case-insensitive); empty = any email Access let through
	Client     *http.Client
	Now        func() time.Time
	MinRefresh time.Duration // least time between two fetches of the keys (default 1 minute)
}

// Identity is who the token says the caller is.
type Identity struct {
	Email    string
	Subject  string
	IssuedAt int64 // the token's iat (Unix seconds), 0 when it has none: one value per Access login
}

// Verifier checks tokens. Safe for concurrent use.
type Verifier struct {
	domain   string
	aud      string
	emails   map[string]bool
	client   *http.Client
	now      func() time.Time
	refresh  time.Duration
	mu       sync.Mutex
	keys     map[string]*rsa.PublicKey
	fetched  time.Time
	hasFetch bool
}

// NewVerifier returns a Verifier; the team domain and audience are required.
func NewVerifier(c Config) (*Verifier, error) {
	domain := strings.TrimRight(strings.TrimSpace(c.TeamDomain), "/")
	if domain == "" || strings.TrimSpace(c.Audience) == "" {
		return nil, errors.New("access: team domain and audience are required")
	}
	v := &Verifier{
		domain: domain, aud: strings.TrimSpace(c.Audience), client: c.Client, now: c.Now,
		refresh: c.MinRefresh, emails: map[string]bool{},
	}
	for _, e := range c.Emails {
		if e = strings.ToLower(strings.TrimSpace(e)); e != "" {
			v.emails[e] = true
		}
	}
	if c.Client == nil {
		v.client = &http.Client{Timeout: fetchTimeout}
	} else {
		cc := *c.Client // a copy, so the caller's client keeps its own redirect rule
		v.client = &cc
	}
	// The keys come from the configured URL only: a redirect is a failure.
	v.client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	if v.now == nil {
		v.now = time.Now
	}
	if v.refresh <= 0 {
		v.refresh = defaultRefresh
	}
	return v, nil
}

type claims struct {
	Iss   string          `json:"iss"`
	Aud   json.RawMessage `json:"aud"`
	Exp   *float64        `json:"exp"`
	Nbf   *float64        `json:"nbf"`
	Iat   *float64        `json:"iat"`
	Email string          `json:"email"`
	Sub   string          `json:"sub"`
}

// Verify returns the identity in token, or ErrInvalid.
func (v *Verifier) Verify(ctx context.Context, token string) (Identity, error) {
	if token == "" || len(token) > maxTokenBytes {
		return Identity{}, ErrInvalid
	}
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return Identity{}, ErrInvalid
	}
	var header struct {
		Alg string `json:"alg"`
		Kid string `json:"kid"`
	}
	if !decodeJSON(parts[0], &header) || header.Alg != "RS256" || header.Kid == "" {
		return Identity{}, ErrInvalid
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil || len(sig) == 0 {
		return Identity{}, ErrInvalid
	}
	key := v.key(ctx, header.Kid)
	if key == nil {
		return Identity{}, ErrInvalid
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if rsa.VerifyPKCS1v15(key, crypto.SHA256, sum[:], sig) != nil {
		return Identity{}, ErrInvalid
	}
	// Only now is the payload trusted.
	var c claims
	if !decodeJSON(parts[1], &c) || c.Iss != v.domain || !v.hasAudience(c.Aud) {
		return Identity{}, ErrInvalid
	}
	now := v.now()
	if c.Exp == nil || !now.Before(unix(*c.Exp).Add(leeway)) {
		return Identity{}, ErrInvalid
	}
	if c.Nbf != nil && now.Add(leeway).Before(unix(*c.Nbf)) {
		return Identity{}, ErrInvalid
	}
	if c.Iat != nil && now.Add(leeway).Before(unix(*c.Iat)) {
		return Identity{}, ErrInvalid
	}
	email := strings.TrimSpace(c.Email)
	if email == "" || (len(v.emails) > 0 && !v.emails[strings.ToLower(email)]) {
		return Identity{}, ErrInvalid
	}
	id := Identity{Email: email, Subject: c.Sub}
	if c.Iat != nil {
		id.IssuedAt = int64(*c.Iat)
	}
	return id, nil
}

func unix(f float64) time.Time { return time.Unix(int64(f), 0) }

func decodeJSON(seg string, v any) bool {
	b, err := base64.RawURLEncoding.DecodeString(seg)
	return err == nil && json.Unmarshal(b, v) == nil
}

func (v *Verifier) hasAudience(raw json.RawMessage) bool {
	var one string
	if json.Unmarshal(raw, &one) == nil {
		return one == v.aud
	}
	var many []string
	if json.Unmarshal(raw, &many) == nil {
		for _, a := range many {
			if a == v.aud {
				return true
			}
		}
	}
	return false
}

// key returns the public key for kid. The first call loads the keys; an
// unknown kid triggers a refresh, at most one per MinRefresh, so a caller
// sending random kids cannot make us hammer Cloudflare.
func (v *Verifier) key(ctx context.Context, kid string) *rsa.PublicKey {
	v.mu.Lock()
	defer v.mu.Unlock()
	if k, ok := v.keys[kid]; ok {
		return k
	}
	now := v.now()
	if v.hasFetch && now.Sub(v.fetched) < v.refresh {
		return nil
	}
	v.hasFetch, v.fetched = true, now
	if keys, err := v.fetch(ctx); err == nil {
		v.keys = keys // a failed fetch keeps the keys we have
	}
	return v.keys[kid]
}

func (v *Verifier) fetch(ctx context.Context) (map[string]*rsa.PublicKey, error) {
	ctx, cancel := context.WithTimeout(ctx, fetchTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, v.domain+"/cdn-cgi/access/certs", nil)
	if err != nil {
		return nil, err
	}
	resp, err := v.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, errors.New("access: keys endpoint answered " + resp.Status)
	}
	var doc struct {
		Keys []struct {
			Kid string `json:"kid"`
			Kty string `json:"kty"`
			N   string `json:"n"`
			E   string `json:"e"`
		} `json:"keys"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxJWKSBytes)).Decode(&doc); err != nil {
		return nil, err
	}
	keys := map[string]*rsa.PublicKey{}
	for _, k := range doc.Keys {
		if k.Kty != "RSA" || k.Kid == "" {
			continue
		}
		n, err1 := base64.RawURLEncoding.DecodeString(k.N)
		e, err2 := base64.RawURLEncoding.DecodeString(k.E)
		if err1 != nil || err2 != nil {
			continue
		}
		exp := new(big.Int).SetBytes(e)
		pub := &rsa.PublicKey{N: new(big.Int).SetBytes(n)}
		if !exp.IsInt64() || exp.Int64() < 3 || exp.Int64() > 1<<31-1 || pub.N.BitLen() < minKeyBits {
			continue
		}
		pub.E = int(exp.Int64())
		keys[k.Kid] = pub
	}
	if len(keys) == 0 {
		return nil, errors.New("access: no usable keys")
	}
	return keys, nil
}
