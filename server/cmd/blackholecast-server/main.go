// Command blackholecast-server runs the BlackholeCast sync server.
package main

import (
	"context"
	"errors"
	"flag"
	"log/slog"
	"net"
	"net/http"
	"net/mail"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unicode"

	"blackholecast/server/internal/errsummary"
	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/mailer"
	"blackholecast/server/internal/podcastindex"
	"blackholecast/server/internal/radiobrowser"
	"blackholecast/server/internal/store"
)

// defaultMailFrom is the sender when MAIL_FROM is not set.
const defaultMailFrom = "BlackholeCast <login@blackholecast.com>"

// newMailer builds the mail provider client; tests replace it.
var newMailer = func(apiKey, from string) mailer.Mailer { return mailer.NewResend(apiKey, from) }

// newLettermintMailer builds the Lettermint client; tests replace it.
var newLettermintMailer = func(token, from string) mailer.Mailer { return mailer.NewLettermint(token, from) }

const (
	providerLettermint = "lettermint"
	providerResend     = "resend"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

// commit is the full commit sha the image was built from, set at build time
// with -ldflags "-X main.commit=..." (the Dockerfile passes SOURCE_COMMIT).
// /health reports it so the deploy workflow can tell which commit runs; empty
// when unknown. Unlike version (shortened, shown in User-Agents and the daily
// report) it is never shortened.
var commit = ""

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

// baseOptions are the options run() gives the API on top of newHandler's:
// the counters, the cache invalidators and the commit /health reports.
func baseOptions(stats *errsummary.Counters, inv *httpapi.AnnouncementsInvalidator, minInv *httpapi.MinBuildInvalidator) []httpapi.Option {
	return []httpapi.Option{httpapi.WithCommit(commit), httpapi.WithStats(stats), httpapi.WithAnnouncementsInvalidator(inv), httpapi.WithMinBuildInvalidator(minInv)}
}

func run(addr string) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	stats := errsummary.New(time.Now)
	inv := &httpapi.AnnouncementsInvalidator{}
	minInv := &httpapi.MinBuildInvalidator{}
	extra := baseOptions(stats, inv, minInv)
	st, closeStore, err := openStore(ctx, os.Getenv)
	if err != nil {
		return err
	}
	defer closeStore()
	var announcements store.AnnouncementStore
	var minBuilds store.MinBuildStore
	var shares store.ShareStore
	var loginMail store.LoginMailStore
	shareHost, shareOpts := shareSettings(os.Getenv)
	shareExtra := append([]httpapi.Option{httpapi.WithStats(stats)}, shareOpts...)
	// The report's mailer and address also carry the share cap alert (S5 of
	// odd/tasks/launch-fixes.md); nil when the report is off.
	rep := newReporter(os.Getenv, stats, time.Now)
	if st != nil {
		extra = append(extra, httpapi.WithStore(st))
		if ss, ok := st.(store.ShareStore); ok {
			shares = ss
			shareOpts = append(shareOpts, httpapi.WithShares(withShareCapAlert(ss, rep)))
			shareExtra = append(shareExtra, httpapi.WithShares(ss))
		}
		if lm, ok := st.(store.LoginMailStore); ok {
			loginMail = lm
			if alert := newLoginMailAlert(lm, rep); alert != nil {
				extra = append(extra, httpapi.WithLoginMailAlert(alert))
			}
		}
		if as, ok := st.(store.AnnouncementStore); ok {
			announcements = as
			extra = append(extra, httpapi.WithAnnouncements(as))
		}
		if mb, ok := st.(store.MinBuildStore); ok {
			minBuilds = mb
			extra = append(extra, httpapi.WithMinBuild(mb))
		}
		if ts, ok := st.(transcriptStore); ok {
			extra = append(extra, httpapi.WithTranscripts(ts))
			purgedBlobs := make(chan struct{})
			go func() {
				defer close(purgedBlobs)
				purgeOrphanBlobs(ctx, ts, purgeInterval, time.Now)
			}()
			defer func() { stop(); <-purgedBlobs }()
		}
		// Retention does not depend on traffic: purge at start-up (in
		// store.Open) and then every purgeInterval until shutdown.
		purged := make(chan struct{})
		go func() {
			defer close(purged)
			purgeLoginCodes(ctx, st, purgeInterval, time.Now)
		}()
		defer func() { stop(); <-purged }()
	}

	// Started after the store is open, so the report can read the share total.
	if rep != nil {
		connectReport(rep, st, shareHost)
		reported := make(chan struct{})
		go func() { defer close(reported); rep.Run(ctx) }()
		defer func() { stop(); <-reported }()
	}

	extra = append(extra, shareOpts...)
	api := withShareHost(shareHost, newHandler(os.Getenv, extra...), newShareHandler(os.Getenv, shareExtra...))
	srv := &http.Server{
		Addr:              addr,
		Handler:           withBackoffice(os.Getenv, api, announcements, inv, minBuilds, minInv, shares, loginMail),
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

// purgeInterval is how often login code rows older than
// store.LoginCodeRetention are deleted (also once at start-up, in store.Open).
const purgeInterval = time.Hour

type loginCodePurger interface {
	PurgeLoginCodes(ctx context.Context, olderThan time.Time) (int64, error)
}

// purgeLoginCodes deletes login codes older than store.LoginCodeRetention
// every interval until ctx ends. A failure is logged as a fixed line (driver
// errors can embed values) and retried at the next tick.
func purgeLoginCodes(ctx context.Context, p loginCodePurger, interval time.Duration, now func() time.Time) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if _, err := p.PurgeLoginCodes(ctx, now().Add(-store.LoginCodeRetention)); err != nil && ctx.Err() == nil {
				slog.Warn("login code purge failed")
			}
		}
	}
}

// transcriptStore is what the server needs of the store for generated
// transcripts: the blob storage and the purge of blobs nothing describes.
type transcriptStore interface {
	store.BlobStore
	orphanBlobPurger
}

type orphanBlobPurger interface {
	PurgeOrphanBlobs(ctx context.Context, olderThan time.Time) (int64, error)
}

// purgeOrphanBlobs deletes transcript blobs without live metadata older than
// store.OrphanBlobGrace once at start-up and then every interval until ctx
// ends, so a server that restarts more often than the interval still purges. A
// failure is logged as a fixed line and retried at the next tick.
func purgeOrphanBlobs(ctx context.Context, p orphanBlobPurger, interval time.Duration, now func() time.Time) {
	purge := func() {
		if _, err := p.PurgeOrphanBlobs(ctx, now().Add(-store.OrphanBlobGrace)); err != nil && ctx.Err() == nil {
			slog.Warn("orphan transcript blob purge failed")
		}
	}
	purge()
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			purge()
		}
	}
}

// transcriptLimits reads the transcript limits (S10): the largest compressed
// upload, and the compressed bytes and number of transcripts one user may keep,
// from BLACKHOLECAST_TRANSCRIPT_MAX_BYTES, BLACKHOLECAST_TRANSCRIPT_QUOTA_BYTES
// and BLACKHOLECAST_TRANSCRIPT_QUOTA_COUNT. A variable that is unset keeps the
// default; one that is not a positive whole number keeps it too and logs a
// warning that names the variable, never its value.
func transcriptLimits(getenv func(string) string) httpapi.TranscriptLimits {
	l := httpapi.DefaultTranscriptLimits()
	read := func(name string) (int64, bool) {
		v := strings.TrimSpace(getenv(name))
		if v == "" {
			return 0, false
		}
		n, err := strconv.ParseInt(v, 10, strconv.IntSize) // fits an int, the type of the count
		if err != nil || n <= 0 {
			slog.Warn("transcript limit ignored: not a positive whole number, the default applies", "var", name)
			return 0, false
		}
		return n, true
	}
	if n, ok := read("BLACKHOLECAST_TRANSCRIPT_MAX_BYTES"); ok {
		l.MaxBytes = n
	}
	if n, ok := read("BLACKHOLECAST_TRANSCRIPT_QUOTA_BYTES"); ok {
		l.QuotaBytes = n
	}
	if n, ok := read("BLACKHOLECAST_TRANSCRIPT_QUOTA_COUNT"); ok {
		l.QuotaCount = int(n)
	}
	return l
}

// openStore connects to Postgres and applies migrations when DATABASE_URL is
// set. Without it accounts are disabled: it returns a nil store and the
// account routes answer 503 accounts_unavailable. The URL is never logged and
// errors never contain it. The returned func closes the store.
func openStore(ctx context.Context, getenv func(string) string) (store.Store, func(), error) {
	url := getenv("DATABASE_URL")
	if url == "" {
		slog.Warn("accounts disabled: DATABASE_URL is not set")
		return nil, func() {}, nil
	}
	p, err := store.Open(ctx, url)
	if err != nil {
		return nil, func() {}, err
	}
	slog.Info("accounts enabled")
	return p, p.Close, nil
}

// newHandler builds the API handler. Search and discovery (/v1/discover/*,
// /v1/podcasts/byguid) are enabled only when both
// PODCASTINDEX_API_KEY and PODCASTINDEX_API_SECRET are set; otherwise the
// endpoints answer 503 and the rest of the server works. Podcast submission
// (POST /v1/podcasts/submit) needs both PODCASTINDEX_RW_KEY and
// PODCASTINDEX_RW_SECRET; without them it answers 503 submission_unavailable. Login code emails
// need LETTERMINT_API_TOKEN or RESEND_API_KEY (sender MAIL_FROM; Lettermint
// wins when both are set); without either code requests answer 503
// mail_unavailable. BLACKHOLECAST_REVIEW_EMAIL with BLACKHOLECAST_REVIEW_CODE
// enable the store review account (see reviewAccount). Accounts need a store
// passed in extra (see openStore). Live radio (/v1/radio/*) needs no key and is
// on unless BLACKHOLECAST_RADIO_ENABLED is false (see radioOption). The values
// are never logged.
func newHandler(getenv func(string) string, extra ...httpapi.Option) http.Handler {
	opts := []httpapi.Option{
		httpapi.WithTrustCFConnectingIP(getenv("BLACKHOLECAST_TRUST_CF_CONNECTING_IP") == "true"),
		httpapi.WithTranscriptLimits(transcriptLimits(getenv)),
	}
	if provider, key, from := mailSettings(getenv); provider != "" {
		slog.Info("mail provider", "provider", provider)
		if provider == providerLettermint && strings.TrimSpace(getenv("RESEND_API_KEY")) != "" {
			slog.Info("LETTERMINT_API_TOKEN and RESEND_API_KEY are both set: using Lettermint; unset LETTERMINT_API_TOKEN to go back to Resend")
		}
		if provider == providerResend && !strings.HasPrefix(key, "re_") {
			slog.Warn("RESEND_API_KEY does not start with re_; check for quotes or extra characters around the pasted value")
		}
		opts = append(opts, httpapi.WithMailer(buildMailer(provider, key, from)))
	} else {
		slog.Warn("email disabled: neither LETTERMINT_API_TOKEN nor RESEND_API_KEY is set, login code requests answer 503")
	}
	if opt := reviewAccount(getenv); opt != nil {
		opts = append(opts, opt)
	}
	opts = append(opts, extra...)
	if value := getenv("BLACKHOLECAST_APP_TOKEN"); len(httpapi.AppTokens(value)) > 0 {
		opts = append(opts, httpapi.WithAppToken(value))
		slog.Info("app token enabled", "tokens", len(httpapi.AppTokens(value)))
	} else {
		slog.Warn("app token disabled: BLACKHOLECAST_APP_TOKEN is not set, every /v1 request is allowed, including the account routes (development only)")
	}
	apiKey := getenv("PODCASTINDEX_API_KEY")
	apiSecret := getenv("PODCASTINDEX_API_SECRET")
	ua := podcastindex.WithUserAgent("BlackholeCast-server/" + version)
	var read *podcastindex.Client
	if apiKey == "" || apiSecret == "" {
		slog.Warn("search disabled: PODCASTINDEX_API_KEY and PODCASTINDEX_API_SECRET must both be set")
	} else {
		slog.Info("search enabled")
		read = podcastindex.New(apiKey, apiSecret, ua)
		opts = append(opts, httpapi.WithSearcher(read), httpapi.WithDiscoverer(read))
	}
	if opt := radioOption(getenv, "BlackholeCast-Server/"+version); opt != nil {
		opts = append(opts, opt)
	}
	rwKey := getenv("PODCASTINDEX_RW_KEY")
	rwSecret := getenv("PODCASTINDEX_RW_SECRET")
	if rwKey == "" || rwSecret == "" {
		slog.Warn("submission disabled: PODCASTINDEX_RW_KEY and PODCASTINDEX_RW_SECRET must both be set, podcast submissions answer 503")
	} else {
		slog.Info("submission enabled")
		write := podcastindex.New(rwKey, rwSecret, ua)
		if read == nil {
			read = write // a read-write key can also look feeds up
		}
		opts = append(opts, httpapi.WithSubmitter(podcastindex.NewSubmitter(read, write)))
	}
	return httpapi.NewHandler(opts...)
}

// radioOption enables live radio (radio-browser.info, no key needed) unless
// BLACKHOLECAST_RADIO_ENABLED is false (any value strconv.ParseBool reads as
// false; an unreadable value logs a warning and leaves radio on).
// BLACKHOLECAST_RADIO_BROWSER_URL (comma-separated API roots, for tests and
// local runs) replaces the discovery of radio-browser's servers.
func radioOption(getenv func(string) string, userAgent string) httpapi.Option {
	if v := strings.TrimSpace(getenv("BLACKHOLECAST_RADIO_ENABLED")); v != "" {
		on, err := strconv.ParseBool(v)
		if err != nil {
			slog.Warn("BLACKHOLECAST_RADIO_ENABLED is not a boolean; radio stays enabled")
		} else if !on {
			slog.Warn("radio disabled: BLACKHOLECAST_RADIO_ENABLED is false, radio endpoints answer 503")
			return nil
		}
	}
	opts := []radiobrowser.Option{radiobrowser.WithUserAgent(userAgent)}
	if raw := strings.TrimSpace(getenv("BLACKHOLECAST_RADIO_BROWSER_URL")); raw != "" {
		var urls []string
		for _, u := range strings.Split(raw, ",") {
			if u = strings.TrimSpace(u); u != "" {
				urls = append(urls, u)
			}
		}
		opts = append(opts, radiobrowser.WithBaseURLs(urls...))
	}
	slog.Info("radio enabled")
	return httpapi.WithRadio(radiobrowser.New(opts...))
}

// mailSettings returns the mail provider in use, its trimmed credential and
// the sender, MAIL_FROM or defaultMailFrom. A set LETTERMINT_API_TOKEN selects
// Lettermint (it wins over RESEND_API_KEY, so the cutover and the rollback are
// one setting in Coolify); otherwise a set RESEND_API_KEY selects Resend. The
// provider is "" when neither is set.
func mailSettings(getenv func(string) string) (provider, key, from string) {
	from = strings.TrimSpace(getenv("MAIL_FROM"))
	if from == "" {
		from = defaultMailFrom
	}
	if token := strings.TrimSpace(getenv("LETTERMINT_API_TOKEN")); token != "" {
		return providerLettermint, token, from
	}
	if key = strings.TrimSpace(getenv("RESEND_API_KEY")); key != "" {
		return providerResend, key, from
	}
	return "", "", from
}

// buildMailer returns the client of a provider chosen by mailSettings.
func buildMailer(provider, key, from string) mailer.Mailer {
	if provider == providerLettermint {
		return newLettermintMailer(key, from)
	}
	return newMailer(key, from)
}

// defaultReportHour is the UTC hour of the daily server report when
// BLACKHOLECAST_REPORT_HOUR_UTC is not set.
const defaultReportHour = 7

// newReporter builds the daily error summary mailer: BLACKHOLECAST_REPORT_EMAIL
// is the recipient, BLACKHOLECAST_REPORT_HOUR_UTC (0-23, default 7) the hour,
// and mail must be configured (LETTERMINT_API_TOKEN or RESEND_API_KEY). Unset address: off, silently.
// Any invalid setting: off with a start-up warning that names the problem,
// never a value.
func newReporter(getenv func(string) string, stats *errsummary.Counters, now func() time.Time) *errsummary.Reporter {
	raw := getenv("BLACKHOLECAST_REPORT_EMAIL")
	if raw == "" {
		return nil
	}
	to := strings.TrimSpace(raw)
	if a, err := mail.ParseAddress(to); err != nil || a.Address != to || len(to) > 254 || strings.ContainsAny(to, " \t\r\n") {
		slog.Warn("server report disabled: BLACKHOLECAST_REPORT_EMAIL is not a plain email address")
		return nil
	}
	hour := defaultReportHour
	if rawHour := getenv("BLACKHOLECAST_REPORT_HOUR_UTC"); rawHour != "" {
		h, err := strconv.Atoi(strings.TrimSpace(rawHour))
		if err != nil || h < 0 || h > 23 {
			slog.Warn("server report disabled: BLACKHOLECAST_REPORT_HOUR_UTC must be a whole number from 0 to 23")
			return nil
		}
		hour = h
	}
	provider, key, from := mailSettings(getenv)
	if provider == "" {
		slog.Warn("server report disabled: neither LETTERMINT_API_TOKEN nor RESEND_API_KEY is set")
		return nil
	}
	slog.Info("server report enabled", "hour_utc", hour)
	return &errsummary.Reporter{
		Counters: stats, Mailer: buildMailer(provider, key, from), To: to, Hour: hour,
		Version: version, Name: serverName(getenv), Started: now(), Now: now,
	}
}

// serverName is BLACKHOLECAST_SERVER_NAME: what tells the reports of the
// production and the development server apart. Control characters are dropped
// (it goes into the mail subject) and it is cut to 40 characters; "unnamed"
// when it is unset or empty.
func serverName(getenv func(string) string) string {
	name := strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, getenv("BLACKHOLECAST_SERVER_NAME"))
	name = strings.TrimSpace(name)
	if r := []rune(name); len(r) > 40 {
		name = string(r[:40])
	}
	if name == "" {
		return "unnamed"
	}
	return name
}

// connectReport gives the reporter what it reads from the store at send time.
// A reader the store cannot serve stays nil and shows "unavailable".
func connectReport(rep *errsummary.Reporter, st store.Store, shareHost string) {
	if st == nil {
		return
	}
	rep.ShareHost = shareHost
	rep.LoginMail = true // accounts are on: the report counts login codes
	rep.ActiveAccounts = st.ActiveUsersSince
	if sz, ok := st.(store.DatabaseSizer); ok {
		rep.DatabaseSize = sz.DatabaseSize
	}
	if ss, ok := st.(store.ShareStore); ok {
		rep.ShareTotal = ss.CountShares
		rep.RecentShares = func(ctx context.Context, since time.Time, limit int) ([]errsummary.Shared, error) {
			list, err := ss.ListSharesCreatedSince(ctx, since, limit)
			if err != nil {
				return nil, err
			}
			out := make([]errsummary.Shared, len(list))
			for i, x := range list {
				out[i] = errsummary.Shared{Kind: x.Kind, Title: x.Title, PodcastTitle: x.PodcastTitle, Code: x.Code}
			}
			return out, nil
		}
	}
}

// reviewAccount reads the app store review account: BLACKHOLECAST_REVIEW_EMAIL
// signs in with the fixed 6-digit BLACKHOLECAST_REVIEW_CODE and gets no email.
// Both must be set and valid; otherwise it is disabled with a warning. The
// values are never logged.
func reviewAccount(getenv func(string) string) httpapi.Option {
	rawEmail, rawCode := getenv("BLACKHOLECAST_REVIEW_EMAIL"), getenv("BLACKHOLECAST_REVIEW_CODE")
	if rawEmail == "" && rawCode == "" {
		return nil
	}
	email, code := strings.TrimSpace(rawEmail), strings.TrimSpace(rawCode)
	if email == "" || code == "" {
		slog.Warn("review account disabled: BLACKHOLECAST_REVIEW_EMAIL and BLACKHOLECAST_REVIEW_CODE must both be set")
		return nil
	}
	opt, err := httpapi.ReviewAccount(email, code)
	if err != nil {
		slog.Warn("review account disabled: " + err.Error())
		return nil
	}
	slog.Info("review account enabled")
	return opt
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
