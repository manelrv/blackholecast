package httpapi

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"sync"
	"time"

	"blackholecast/server/internal/store"
)

// Request headers the apps send on every /v1 request (T9 of
// odd/tasks/launch-fixes.md): the platform the app runs on and its build
// number, the same two values the announcements query takes.
const (
	appPlatformHeader = "X-App-Platform"
	appBuildHeader    = "X-App-Build"
)

// minBuildTTL is how long the minimums and the highest builds read from the
// store are kept; a failed read waits as long before the next attempt.
const minBuildTTL = time.Minute

// minBuildStoreTimeout bounds each store call of the gate, so a stuck database
// delays one request by this much at most (calls never overlap, see gate).
const minBuildStoreTimeout = 2 * time.Second

// WithMinBuild enables the minimum app build: a /v1 request that says (with
// X-App-Platform and X-App-Build) it comes from a build below the minimum the
// store holds for its platform is answered 426 upgrade_required, and the
// highest build seen per platform is recorded. Without it nothing is refused.
func WithMinBuild(s store.MinBuildStore) Option {
	return func(c *config) { c.minBuild = s }
}

// MinBuildInvalidator lets the backoffice drop the minimum build cache of this
// process after a write, so a change applies at once. Other replicas keep
// their values until the 1-minute TTL ends. The zero value is ready; pass it
// with WithMinBuildInvalidator and call Invalidate from the writer.
type MinBuildInvalidator struct {
	mu sync.Mutex
	fn func()
}

// Invalidate makes the next request read the minimums again; it does nothing
// before the handler exists.
func (i *MinBuildInvalidator) Invalidate() {
	i.mu.Lock()
	fn := i.fn
	i.mu.Unlock()
	if fn != nil {
		fn()
	}
}

// WithMinBuildInvalidator connects inv to the minimum build cache.
func WithMinBuildInvalidator(inv *MinBuildInvalidator) Option {
	return func(c *config) { c.minBuildInv = inv }
}

// buildGate holds what the gate knows in memory. Requests never wait for the
// store except the one that starts a refresh, or a write of a higher build.
type buildGate struct {
	st  store.MinBuildStore
	now func() time.Time

	mu         sync.Mutex
	mins       map[string]int // last known minimum per platform
	seen       map[string]int // highest build known to be stored per platform
	readAt     time.Time      // when the last read was attempted (failed or not)
	read       bool           // a read was attempted since the last invalidation
	refreshing bool
	refreshGen int // generation the in-flight refresh started under
	gen        int // bumped by every invalidation; a refresh started under an older one is discarded

	pending map[string]int       // highest build observed per platform and not yet stored
	writing map[string]bool      // a write of a highest build is in flight, per platform
	wroteAt map[string]time.Time // when the last write of a platform started (successful or not)
}

// requireMinBuild answers 426 upgrade_required to /v1 requests from a build
// below the minimum of its platform. It runs after the app token check and
// before rate limiting and the handlers. Missing, repeated or malformed
// headers mean "unknown build": the request goes on (apps from before this
// check cannot handle a 426 and must keep working). A store that cannot be
// read never refuses a request: the last known minimums stay, and with none
// nothing is refused.
func requireMinBuild(cfg config, next http.Handler) http.Handler {
	if cfg.minBuild == nil {
		return next
	}
	g := &buildGate{st: cfg.minBuild, now: cfg.now, mins: map[string]int{}, seen: map[string]int{}, pending: map[string]int{}, writing: map[string]bool{}, wroteAt: map[string]time.Time{}}
	if inv := cfg.minBuildInv; inv != nil {
		inv.mu.Lock()
		inv.fn = g.invalidate
		inv.mu.Unlock()
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !underV1(r.URL.Path) {
			next.ServeHTTP(w, r)
			return
		}
		platform, build, ok := appBuild(r)
		if !ok {
			next.ServeHTTP(w, r)
			return
		}
		// Detached from the request: a client that goes away must not
		// abort the refresh the other requests share.
		ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), minBuildStoreTimeout)
		defer cancel()
		lowest := g.minimum(ctx, platform)
		g.observe(ctx, platform, build)
		if lowest > 0 && build < lowest {
			writeError(w, http.StatusUpgradeRequired, "upgrade_required", "this app version is no longer supported; update the app")
			return
		}
		next.ServeHTTP(w, r)
	})
}

// appBuild reads the platform and build headers; ok is false unless both are
// there once and valid: a platform exactly as store.AppPlatforms names it, and
// a build of ASCII digits only between 1 and store.MaxBuild.
func appBuild(r *http.Request) (platform string, build int, ok bool) {
	ps, bs := r.Header.Values(appPlatformHeader), r.Header.Values(appBuildHeader)
	if len(ps) != 1 || len(bs) != 1 || !store.ValidMinBuildPlatform(ps[0]) || len(bs[0]) == 0 || len(bs[0]) > 10 {
		return "", 0, false
	}
	for _, c := range bs[0] {
		if c < '0' || c > '9' {
			return "", 0, false
		}
	}
	n, err := strconv.Atoi(bs[0])
	if err != nil || n < 1 || n > store.MaxBuild {
		return "", 0, false
	}
	return ps[0], n, true
}

func (g *buildGate) invalidate() {
	g.mu.Lock()
	g.read = false
	g.gen++
	g.mu.Unlock()
}

// minimum returns the minimum of platform (0 = none), reading the store when
// the cache is older than minBuildTTL. Only one request refreshes at a time;
// the others use what is there, except after an invalidation: the first
// request then reads the store itself even if an older refresh is in flight,
// and the older refresh's result is dropped, so a backoffice change is never
// overwritten by older values nor waits for them.
func (g *buildGate) minimum(ctx context.Context, platform string) int {
	g.mu.Lock()
	gen := g.gen
	due := (!g.refreshing || g.refreshGen != gen) && (!g.read || g.now().Sub(g.readAt) >= minBuildTTL)
	if due {
		g.refreshing, g.refreshGen = true, gen
	}
	g.mu.Unlock()
	if due {
		limits, err := g.st.BuildLimits(ctx)
		g.mu.Lock()
		if g.refreshGen == gen {
			g.refreshing = false
		}
		if gen != g.gen {
			err = errors.New("overtaken by an invalidation")
		} else {
			g.read, g.readAt = true, g.now()
		}
		if err == nil {
			g.mins = make(map[string]int, len(limits))
			for p, l := range limits {
				g.mins[p] = l.MinBuild
				g.seen[p] = max(g.seen[p], l.HighestSeen)
			}
		}
		g.mu.Unlock()
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	return g.mins[platform]
}

// observe keeps build as the pending highest of platform when it is above what
// the store is known to hold, and writes the pending highest of platform when
// a write is allowed: none of that platform in flight (writes never overlap)
// and the last one of that platform started at least minBuildTTL ago,
// successful or not (at most one write a minute per platform), so clients
// sending ascending builds cannot turn requests into database writes and one
// platform never delays another. A build seen while writes are not allowed is
// not lost: the next request of its platform after the wait writes the
// maximum. A write never affects the request.
func (g *buildGate) observe(ctx context.Context, platform string, build int) {
	g.mu.Lock()
	if build > g.seen[platform] {
		g.pending[platform] = max(g.pending[platform], build)
	}
	top := g.pending[platform]
	last, wrote := g.wroteAt[platform]
	if top <= g.seen[platform] || g.writing[platform] || (wrote && g.now().Sub(last) < minBuildTTL) {
		g.mu.Unlock()
		return
	}
	g.writing[platform], g.wroteAt[platform] = true, g.now()
	g.mu.Unlock()
	err := g.st.RaiseHighestBuild(ctx, platform, top, g.now())
	g.mu.Lock()
	defer g.mu.Unlock()
	g.writing[platform] = false
	if err == nil {
		g.seen[platform] = max(g.seen[platform], top)
	}
}
