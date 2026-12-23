// Package storetest holds an in-memory store.Store for handler tests and the
// contract suite that both it and the Postgres store must pass.
package storetest

import (
	"bytes"
	"context"
	"strconv"
	"sync"
	"time"

	"blackholecast/server/internal/store"
)

type code struct {
	id               int64
	email            string
	salt, hash       []byte
	attempts         int
	created, expires time.Time
	void, active     bool
	noMail, released bool // sends no mail (review), or its mail failed: not counted in the budget
}

type session struct {
	id, userID, device string
	access             []byte
	accessExpires      time.Time
	prevRefresh        string
	rotatedAt          time.Time
	rotated            bool
	lastUsed           time.Time
}

type refresh struct {
	sessionID string
	expires   time.Time
	used      bool
}

// Fake is an in-memory store.Store with the same semantics as the Postgres
// one (checked by Run). FailNext makes the next call fail, for error paths.
type Fake struct {
	mu            sync.Mutex
	seq           int
	codeSeq       int64
	codes         []*code
	users         map[string]store.User
	sessions      map[string]*session
	refresh       map[string]*refresh
	sync          map[string]*syncData
	blobs         map[string]map[blobKey]fakeBlob // user id -> (blob id, sha256)
	announcements map[string]store.Announcement   // by id
	shares        map[string]store.Share          // by code
	takenDown     map[string]time.Time            // codes taken down, never reissued
	shareCap      int                             // the daily share cap; 0 = the default
	shareAlertDay time.Time                       // the UTC day whose cap alert was claimed
	mailDays      map[time.Time]int               // the login emails counted per UTC day, apart from the codes
	mailCap       int                             // the daily login email cap; 0 = the default
	mailAlerts    map[string]time.Time            // the UTC day each login mail alert was claimed, by kind
	buildLimits   map[string]store.BuildLimit     // by platform
	fail          error
	skip          int
}

// NewFake returns an empty store.
func NewFake() *Fake {
	return &Fake{users: map[string]store.User{}, sessions: map[string]*session{}, refresh: map[string]*refresh{}}
}

// FailNext makes the next store call return err.
func (f *Fake) FailNext(err error) { f.mu.Lock(); f.fail = err; f.mu.Unlock() }

// Counts reports stored rows, to assert deletions.
func (f *Fake) Counts() (users, codes, sessions, refreshTokens int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.users), len(f.codes), len(f.sessions), len(f.refresh)
}

// FailAfter lets the next skip store calls succeed and makes the one after
// them return err (the sync handler first authenticates: skip 1).
func (f *Fake) FailAfter(skip int, err error) { f.mu.Lock(); f.fail, f.skip = err, skip; f.mu.Unlock() }

func (f *Fake) failure() error {
	if f.skip > 0 {
		f.skip--
		return nil
	}
	err := f.fail
	f.fail = nil
	return err
}

func (f *Fake) nextID() string { f.seq++; return "id-" + strconv.Itoa(f.seq) }

func (f *Fake) ReserveLoginCode(_ context.Context, c store.NewLoginCode, lim store.RateLimit) (int64, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	var in []*code
	for _, x := range f.codes {
		if x.email == c.Email && x.created.After(c.Now.Add(-lim.Window)) {
			in = append(in, x)
		}
	}
	if len(in) >= lim.Max {
		oldest := in[0].created
		for _, x := range in {
			if x.created.Before(oldest) {
				oldest = x.created
			}
		}
		return 0, &store.RateLimitedError{RetryAfter: oldest.Add(lim.Window).Sub(c.Now)}
	}
	if c.DayMax > 0 {
		var day []*code
		for _, x := range f.codes {
			if x.email == c.Email && x.created.After(c.Now.Add(-store.LoginCodeRetention)) {
				day = append(day, x)
			}
		}
		if len(day) >= c.DayMax {
			oldest := day[0].created
			for _, x := range day {
				if x.created.Before(oldest) {
					oldest = x.created
				}
			}
			return 0, &store.RateLimitedError{RetryAfter: oldest.Add(store.LoginCodeRetention).Sub(c.Now)}
		}
	}
	if !c.NoMail {
		if used, limit := f.mailDays[store.ShareDay(c.Now)], f.loginMailCap(); used >= limit {
			return 0, &store.LoginMailLimitError{Used: used, Cap: limit}
		}
		if f.mailDays == nil {
			f.mailDays = map[time.Time]int{}
		}
		f.mailDays[store.ShareDay(c.Now)]++
	}
	for _, x := range f.codes {
		if x.email == c.Email {
			x.void = true
		}
	}
	f.codeSeq++
	id := f.codeSeq
	f.codes = append(f.codes, &code{id: id, email: c.Email, salt: c.Salt, hash: c.Hash, created: c.Now, expires: c.Expires, noMail: c.NoMail})
	return id, nil
}

func (f *Fake) ActivateLoginCode(_ context.Context, id int64) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	for _, x := range f.codes {
		if x.id == id && !x.void {
			x.active = true
		}
	}
	return nil
}

func (f *Fake) PurgeLoginCodes(_ context.Context, before time.Time) (int64, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	kept, n := f.codes[:0], int64(0)
	for _, c := range f.codes {
		if c.created.Before(before) {
			n++
			continue
		}
		kept = append(kept, c)
	}
	f.codes = kept
	return n, nil
}

func (f *Fake) VoidLoginCode(_ context.Context, id int64) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	for _, x := range f.codes {
		if x.id == id {
			if !x.noMail && !x.released {
				f.mailDays[store.ShareDay(x.created)]--
			}
			x.void, x.released = true, true
		}
	}
	return nil
}

func (f *Fake) SignIn(_ context.Context, p store.SignInParams) (store.User, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.User{}, err
	}
	var c *code
	for _, x := range f.codes {
		if x.email == p.Email && x.active && !x.void {
			c = x
		}
	}
	switch {
	case c == nil:
		return store.User{}, store.ErrInvalidCode
	case !c.expires.After(p.Now):
		return store.User{}, store.ErrCodeExpired
	case c.attempts >= p.MaxAttempts:
		return store.User{}, store.ErrTooManyAttempts
	case !p.Check(c.salt, c.hash):
		c.attempts++
		if c.attempts >= p.MaxAttempts {
			return store.User{}, store.ErrTooManyAttempts
		}
		return store.User{}, store.ErrInvalidCode
	}
	c.void = true
	var u store.User
	for _, x := range f.users {
		if x.Email == p.Email {
			u = x
		}
	}
	if u.ID == "" {
		u = store.User{ID: f.nextID(), Email: p.Email, CreatedAt: p.Now}
		f.users[u.ID] = u
		u.Created = true
	}
	f.openSession(u.ID, p.DeviceName, p.Tokens, p.Now)
	return u, nil
}

func (f *Fake) openSession(userID, device string, t store.Tokens, now time.Time) {
	s := &session{id: f.nextID(), userID: userID, device: device, access: t.AccessHash, accessExpires: t.AccessExpires, lastUsed: now}
	f.sessions[s.id] = s
	f.refresh[string(t.RefreshHash)] = &refresh{sessionID: s.id, expires: t.RefreshExpires}
}

func (f *Fake) Refresh(_ context.Context, old []byte, next store.Tokens, now time.Time) (store.User, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.User{}, err
	}
	r, ok := f.refresh[string(old)]
	if !ok {
		return store.User{}, store.ErrInvalidToken
	}
	s := f.sessions[r.sessionID]
	if !r.expires.After(now) {
		return store.User{}, store.ErrInvalidToken // never revokes, used or not
	}
	if r.used {
		if s.rotated && s.prevRefresh == string(old) && now.Sub(s.rotatedAt) < store.RefreshGrace {
			return store.User{}, store.ErrInvalidToken // a retry, not theft
		}
		f.revoke(r.sessionID)
		return store.User{}, store.ErrInvalidToken
	}
	r.used = true
	for h, x := range f.refresh { // like Postgres: drop this session's expired tokens
		if x.sessionID == s.id && !x.expires.After(now) {
			delete(f.refresh, h)
		}
	}
	s.access, s.accessExpires = next.AccessHash, next.AccessExpires
	s.prevRefresh, s.rotatedAt, s.rotated = string(old), now, true
	s.lastUsed = now
	f.refresh[string(next.RefreshHash)] = &refresh{sessionID: s.id, expires: next.RefreshExpires}
	return f.users[s.userID], nil
}

func (f *Fake) revoke(id string) {
	delete(f.sessions, id)
	for h, r := range f.refresh {
		if r.sessionID == id {
			delete(f.refresh, h)
		}
	}
}

func (f *Fake) Authenticate(_ context.Context, access []byte, now time.Time) (store.Session, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.Session{}, err
	}
	for _, s := range f.sessions {
		if bytes.Equal(s.access, access) && s.accessExpires.After(now) {
			if s.lastUsed.Before(now.Add(-5 * time.Minute)) { // coarse, like Postgres
				s.lastUsed = now
			}
			return store.Session{ID: s.id, UserID: s.userID}, nil
		}
	}
	return store.Session{}, store.ErrInvalidToken
}

func (f *Fake) ActiveUsersSince(_ context.Context, since time.Time) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return 0, err
	}
	users := map[string]bool{}
	for _, s := range f.sessions {
		if !s.lastUsed.Before(since) {
			users[s.userID] = true
		}
	}
	return len(users), nil
}

func (f *Fake) Logout(_ context.Context, id string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	f.revoke(id)
	return nil
}

func (f *Fake) GetUser(_ context.Context, id string) (store.User, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.User{}, err
	}
	u, ok := f.users[id]
	if !ok {
		return store.User{}, store.ErrNotFound
	}
	return u, nil
}

func (f *Fake) DeleteUser(_ context.Context, id string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return err
	}
	u, ok := f.users[id]
	if !ok {
		return store.ErrNotFound
	}
	for sid, s := range f.sessions {
		if s.userID == id {
			f.revoke(sid)
		}
	}
	kept := f.codes[:0]
	for _, c := range f.codes {
		if c.email != u.Email {
			kept = append(kept, c)
		}
	}
	f.codes = kept
	delete(f.users, id)
	delete(f.sync, id)
	delete(f.blobs, id)
	return nil
}
