package httpapi

import (
	"strconv"
	"sync"
	"testing"
	"time"
)

func TestCacheAndLimiterStayBoundedUnderConcurrency(t *testing.T) {
	now := func() time.Time { return time.Unix(1_000_000, 0) }
	cache := newSearchCache(50, time.Hour, now)
	lim := newRateLimiter(30, time.Hour, now)

	var wg sync.WaitGroup
	for g := 0; g < 20; g++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := 0; i < 1500; i++ {
				k := strconv.Itoa(g*100000 + i)
				cache.put(k, nil)
				cache.get(k)
				lim.allow("ip-" + k)
			}
		}()
	}
	wg.Wait()

	cache.mu.Lock()
	cn := len(cache.entries)
	cache.mu.Unlock()
	lim.mu.Lock()
	ln := len(lim.clients)
	lim.mu.Unlock()
	if cn > 50 {
		t.Errorf("cache entries = %d, want <= 50", cn)
	}
	if ln > maxTrackedClients {
		t.Errorf("limiter clients = %d, want <= %d", ln, maxTrackedClients)
	}
}

func TestLimiterEvictionKeepsThrottledClients(t *testing.T) {
	now := time.Unix(1_000_000, 0)
	lim := newRateLimiter(2, time.Hour, func() time.Time { return now })
	lim.maxClients = 100

	lim.allow("victim")
	lim.allow("victim")
	if ok, _ := lim.allow("victim"); ok {
		t.Fatal("victim should be throttled")
	}
	for i := 0; i < 5000; i++ { // churn far beyond capacity with unexpired idle clients
		lim.allow("other-" + strconv.Itoa(i))
	}
	if ok, _ := lim.allow("victim"); ok {
		t.Error("throttled client was reset by eviction")
	}
	lim.mu.Lock()
	n := len(lim.clients)
	lim.mu.Unlock()
	if n > 100 {
		t.Errorf("clients = %d, want <= 100", n)
	}
}

func TestLimiterEvictionPrefersExpired(t *testing.T) {
	now := time.Unix(1_000_000, 0)
	lim := newRateLimiter(1, time.Minute, func() time.Time { return now })
	lim.maxClients = 10
	lim.allow("throttled")
	lim.allow("throttled")
	for i := 0; i < 9; i++ {
		lim.allow("old-" + strconv.Itoa(i))
	}
	now = now.Add(30 * time.Second)
	lim.allow("throttled")          // still throttled, same window
	now = now.Add(31 * time.Second) // old-* and throttled windows expired
	lim.allow("fresh")              // table full: expired entries go first
	lim.mu.Lock()
	_, has := lim.clients["fresh"]
	lim.mu.Unlock()
	if !has {
		t.Error("fresh client not tracked")
	}
}
