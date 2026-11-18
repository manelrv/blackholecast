// Command blackholecast-server runs the BlackholeCast sync server.
package main

import (
	"context"
	"errors"
	"flag"
	"log/slog"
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
	flag.Parse()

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

// newHandler builds the API handler. Search is enabled only when both
// PODCASTINDEX_API_KEY and PODCASTINDEX_API_SECRET are set; otherwise the
// endpoint answers 503 and the rest of the server works. The values are never
// logged.
func newHandler(getenv func(string) string) http.Handler {
	apiKey := getenv("PODCASTINDEX_API_KEY")
	apiSecret := getenv("PODCASTINDEX_API_SECRET")
	if apiKey == "" || apiSecret == "" {
		slog.Warn("search disabled: PODCASTINDEX_API_KEY and PODCASTINDEX_API_SECRET must both be set")
		return httpapi.NewHandler()
	}
	slog.Info("search enabled")
	client := podcastindex.New(apiKey, apiSecret, podcastindex.WithUserAgent("BlackholeCast-server/"+version))
	return httpapi.NewHandler(httpapi.WithSearcher(client))
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
