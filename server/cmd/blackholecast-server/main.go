// Command blackholecast-server runs the BlackholeCast sync server.
package main

import (
	"context"
	"errors"
	"flag"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/podcastindex"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

func main() {
	addr := flag.String("addr", envOr("BLACKHOLECAST_ADDR", ":8080"), "listen address")
	healthcheck := flag.Bool("healthcheck", false, "probe GET /health on the local listen port and exit 0 (healthy) or 1")
	flag.Parse()

	if *healthcheck {
		os.Exit(runHealthcheck(*addr, &http.Client{Timeout: 3 * time.Second}))
	}
	if err := run(*addr); err != nil {
		slog.Error("server stopped", "err", err)
		os.Exit(1)
	}
}

func run(addr string) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	srv := &http.Server{
		Addr:              addr,
		Handler:           newHandler(os.Getenv),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	errCh := make(chan error, 1)
	go func() {
		slog.Info("listening", "addr", addr)
		errCh <- srv.ListenAndServe()
	}()

	select {
	case err := <-errCh:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return err
	case <-ctx.Done():
	}

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return srv.Shutdown(shutdownCtx)
}

// runHealthcheck probes GET /health on the configured listen address addr
// and returns the process exit code: 0 on a direct HTTP 200, 1 otherwise.
// An explicit host is probed as is; a wildcard host (empty, 0.0.0.0, ::)
// probes 127.0.0.1, and for "::" also [::1]. Redirects are not followed. It
// exists so a distroless image (no shell, no curl) can define a container
// HEALTHCHECK; a port override must reach both the server and the probe, so
// set it through BLACKHOLECAST_ADDR rather than only the -addr flag.
func runHealthcheck(addr string, client *http.Client) int {
	host, port, err := net.SplitHostPort(addr)
	if err != nil || port == "" {
		return 1
	}
	hosts := []string{host}
	switch host {
	case "", "0.0.0.0":
		hosts = []string{"127.0.0.1"}
	case "::":
		hosts = []string{"127.0.0.1", "::1"}
	}
	c := *client
	c.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	if c.Transport == nil {
		// Direct connection only: an HTTP_PROXY in the container environment
		// must not answer for (or hide) the local listener.
		c.Transport = &http.Transport{Proxy: nil}
	}
	for _, h := range hosts {
		resp, err := c.Get("http://" + net.JoinHostPort(h, port) + "/health")
		if err != nil {
			continue
		}
		resp.Body.Close()
		if resp.StatusCode == http.StatusOK {
			return 0
		}
	}
	return 1
}

// newHandler builds the API handler. Search is enabled only when both
// PODCASTINDEX_API_KEY and PODCASTINDEX_API_SECRET are set; otherwise the
// endpoint answers 503 and the rest of the server works. The values are never
// logged.
func newHandler(getenv func(string) string) http.Handler {
	opts := []httpapi.Option{httpapi.WithTrustCFConnectingIP(getenv("BLACKHOLECAST_TRUST_CF_CONNECTING_IP") == "true")}
	if token := getenv("BLACKHOLECAST_APP_TOKEN"); token != "" {
		opts = append(opts, httpapi.WithAppToken(token))
	} else {
		slog.Warn("app token disabled: BLACKHOLECAST_APP_TOKEN is not set, every /v1 request is allowed")
	}
	apiKey := getenv("PODCASTINDEX_API_KEY")
	apiSecret := getenv("PODCASTINDEX_API_SECRET")
	if apiKey == "" || apiSecret == "" {
		slog.Warn("search disabled: PODCASTINDEX_API_KEY and PODCASTINDEX_API_SECRET must both be set")
		return httpapi.NewHandler(opts...)
	}
	slog.Info("search enabled")
	client := podcastindex.New(apiKey, apiSecret, podcastindex.WithUserAgent("BlackholeCast-server/"+version))
	return httpapi.NewHandler(append(opts, httpapi.WithSearcher(client))...)
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
