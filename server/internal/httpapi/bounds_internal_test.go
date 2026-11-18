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
