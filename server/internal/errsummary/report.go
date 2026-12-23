package errsummary

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"

	"blackholecast/server/internal/mailer"
)

const day = 24 * time.Hour

// Format renders the report email for one window ending at now. started is
// when the process started (for the uptime).
func Format(s Snapshot, version string, now, started time.Time) (subject, body string) {
	now = now.UTC()
	n := s.Errors()
	noun := "errors"
	if n == 1 {
		noun = "error"
	}
	date := now.Format("2006-01-02")
	title := "BlackholeCast server report " + date
	if s.ServerName != "" {
		title = "BlackholeCast server report " + s.ServerName + " " + date
	}
	subject = fmt.Sprintf("%s: %d %s", title, n, noun)

	var b strings.Builder
	fmt.Fprintf(&b, "%s\n\n", title)
	since := s.Since.UTC().Format("2006-01-02 15:04")
	switch d := now.Sub(s.Since); {
	case d < day:
		fmt.Fprintf(&b, "Window: since %s UTC (shorter than 24 h, the counters restart with the server)\n", since)
	case d >= day+time.Hour:
		fmt.Fprintf(&b, "Window: since %s UTC (longer than 24 h, it includes a report that could not be sent)\n", since)
	default:
		fmt.Fprintf(&b, "Window: last 24 h, ending %s UTC\n", now.Format("2006-01-02 15:04"))
	}
	if version == "" || version == "dev" {
		version = "version unknown (dev build; enable Include Source Commit in Coolify)"
	}
	fmt.Fprintf(&b, "Server: %s, up %s\n", version, uptime(now.Sub(started)))
	fmt.Fprintf(&b, "Started: %s UTC\n", started.UTC().Format("2006-01-02 15:04"))
	fmt.Fprintf(&b, "Requests: %d\n", s.Requests)
	if !s.Failed() {
		b.WriteString("No errors in this window.\n")
	}
	if s.ShowShares {
		fmt.Fprintf(&b, "Share links created: %d\n", s.SharesCreated)
		if s.SharesTotal < 0 {
			b.WriteString("Share links stored: unavailable\n")
		} else {
			fmt.Fprintf(&b, "Share links stored: %d\n", s.SharesTotal)
		}
		fmt.Fprintf(&b, "Share links refused by the daily cap: %d\n", s.SharesRefused)
	}
	if s.ShowLoginMail {
		fmt.Fprintf(&b, "Login codes sent: %d\n", s.LoginCodesSent)
		fmt.Fprintf(&b, "Login codes refused by the address limits: %d\n", s.LoginCodesRefusedAddress)
		fmt.Fprintf(&b, "Login codes refused by the daily cap: %d\n", s.LoginCodesRefusedGlobal)
	}

	var rows []string
	for _, g := range groups {
		m := s.Status[g]
		if m["4xx"] == 0 && m["5xx"] == 0 {
			continue
		}
		rows = append(rows, strings.TrimRight(fmt.Sprintf("%-12s%6d%6d  %s", g, m["4xx"], m["5xx"], notableList(m)), " "))
	}
	if len(rows) > 0 {
		b.WriteString("\nHTTP errors by route group\n")
		fmt.Fprintf(&b, "%-12s%6s%6s  %s\n", "Group", "4xx", "5xx", "Notable codes")
		for _, r := range rows {
			b.WriteString(r + "\n")
		}
	}
	routes(&b, s.Routes)
	section(&b, "Mail send failures", s.MailFailures)
	section(&b, "Store errors", s.StoreErrors)
	if s.TokenRejections > 0 {
		fmt.Fprintf(&b, "\nApp token rejections: %d\n", s.TokenRejections)
	}
	appTokenUse(&b, s)
	overview(&b, s)
	return subject, b.String()
}

// appTokenUse writes the share of accepted requests per app token position
// while a rotation is on (more than one token configured); never a value.
func appTokenUse(b *strings.Builder, s Snapshot) {
	if s.AppTokenCount < 2 {
		return
	}
	total := 0
	for _, n := range s.AppTokenUse {
		total += n
	}
	b.WriteString("\nApp token use (accepted requests)\n")
	for pos := 1; pos <= s.AppTokenCount; pos++ {
		n := s.AppTokenUse[pos]
		pct := 0
		if total > 0 {
			pct = int(float64(n)*100/float64(total) + 0.5)
		}
		fmt.Fprintf(b, "  App token %d: %d %% (%d)\n", pos, pct, n)
	}
}

// overview writes the accounts, search, health and shared sections.
func overview(b *strings.Builder, s Snapshot) {
	row := func(label, format string, args ...any) {
		fmt.Fprintf(b, "  %-19s%s\n", label, fmt.Sprintf(format, args...))
	}
	reading := func(r Reading, f func(int64) string) string {
		if !r.OK {
			return "unavailable"
		}
		return f(r.Value)
	}
	number := func(n int64) string { return strconv.FormatInt(n, 10) }

	b.WriteString("\nAccounts and sync\n")
	row("New accounts", "%d", s.NewAccounts)
	row("Deleted accounts", "%d", s.DeletedAccounts)
	row("Active accounts", "%s", reading(s.Active, number))
	row("Sync requests", "%d", s.SyncRequests)

	b.WriteString("\nSearch and discover\n")
	labels := map[string]string{"search": "Search", "discover.home": "Discover home", "discover.trending": "Discover trending",
		"discover.categories": "Discover category", "discover.newshows": "Discover new shows",
		"discover.byperson": "Discover by person", "discover.byguid": "Discover by guid",
		"radio.search": "Radio search", "radio.station": "Radio station"}
	for _, k := range usageKeys {
		row(labels[k], "%d", s.Usage[k])
		if k == "discover.byguid" {
			row("Podcast Index", "%d submitted, %d added, %d refused", s.Submissions[Submitted], s.Submissions[Added], s.Submissions[Refused])
		}
	}

	b.WriteString("\nServer health\n")
	row("Database size", "%s", reading(s.DBSize, byteSize))
	b.WriteString("  Response time p95 per endpoint group\n")
	for _, g := range latencyGroups {
		h := s.Latency[g]
		p95 := "-"
		if ms, over := h.P95(); over {
			p95 = fmt.Sprintf("> %d ms", bucketsMS[len(bucketsMS)-1])
		} else if h.Count() > 0 {
			p95 = fmt.Sprintf("<= %d ms", ms)
		}
		fmt.Fprintf(b, "  %-14s%6d req  %s\n", g, h.Count(), p95)
	}

	if !s.ShowShares {
		return
	}
	b.WriteString("\nShared today\n")
	switch {
	case !s.SharedOK:
		b.WriteString("  unavailable\n")
	case len(s.Shared) == 0:
		b.WriteString("  none\n")
	}
	for _, it := range s.Shared {
		line := it.Kind + ": " + title(it.Title, maxTitleRunes)
		if pt := title(it.PodcastTitle, maxTitleRunes); pt != "" {
			line += " (" + pt + ")"
		}
		fmt.Fprintf(b, "  %s\n    %s\n", line, strings.Map(noControl, it.URL))
	}
}

// byteSize renders a size in bytes with one decimal (KiB, MiB, GiB).
func byteSize(n int64) string {
	if n < 1024 {
		return fmt.Sprintf("%d B", n)
	}
	f, unit := float64(n)/1024, "KiB"
	for _, u := range []string{"MiB", "GiB"} {
		if f < 1024 {
			break
		}
		f, unit = f/1024, u
	}
	return fmt.Sprintf("%.1f %s", f, unit)
}

// routes lists the routes behind 5xx and 429 responses, most frequent first.
func routes(b *strings.Builder, m map[string]int) {
	if len(m) == 0 {
		return
	}
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool {
		if m[keys[i]] != m[keys[j]] {
			return m[keys[i]] > m[keys[j]]
		}
		return keys[i] < keys[j]
	})
	if len(keys) > 5 {
		keys = keys[:5]
	}
	b.WriteString("\nRoutes behind 5xx and 429 (top 5)\n")
	for _, k := range keys {
		fmt.Fprintf(b, "  %s: %d\n", k, m[k])
	}
}

// notableList renders the notable codes of one group, lowest first.
func notableList(m map[string]int) string {
	var codes []int
	for k := range m {
		if c, err := strconv.Atoi(k); err == nil {
			codes = append(codes, c)
		}
	}
	sort.Ints(codes)
	parts := make([]string, len(codes))
	for i, c := range codes {
		parts[i] = fmt.Sprintf("%d: %d", c, m[strconv.Itoa(c)])
	}
	return strings.Join(parts, ", ")
}

func section(b *strings.Builder, title string, m map[string]int) {
	if len(m) == 0 {
		return
	}
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	fmt.Fprintf(b, "\n%s\n", title)
	for _, k := range keys {
		fmt.Fprintf(b, "  %s: %d\n", k, m[k])
	}
}

func uptime(d time.Duration) string {
	if d < 0 {
		d = 0
	}
	mins := int(d / time.Minute)
	days, hours, mins := mins/(24*60), mins/60%24, mins%60
	if days > 0 {
		return fmt.Sprintf("%dd %dh %dm", days, hours, mins)
	}
	return fmt.Sprintf("%dh %dm", hours, mins)
}

// NextRun is the first moment after now at the given UTC hour.
func NextRun(now time.Time, hour int) time.Time {
	now = now.UTC()
	next := time.Date(now.Year(), now.Month(), now.Day(), hour, 0, 0, 0, time.UTC)
	if !next.After(now) {
		next = next.AddDate(0, 0, 1)
	}
	return next
}

// Reporter emails the summary once a day at Hour (UTC).
type Reporter struct {
	Counters *Counters
	Mailer   mailer.Mailer
	To       string
	Hour     int
	Version  string
	Started  time.Time
	Now      func() time.Time
	// After returns a channel that fires after d; nil means time.After.
	After func(d time.Duration) <-chan time.Time
	// ShareTotal reads the number of stored share links; nil leaves the share
	// lines out of the report.
	ShareTotal func(ctx context.Context) (int, error)
	// LoginMail adds the login code lines (sent, refused by the address limits
	// and by the daily cap) to the report: set when accounts are on.
	LoginMail bool
	// Name says which server sent the report (it is in the subject).
	Name string
	// ShareHost is the host of the share links, for the "shared today" URLs.
	ShareHost string
	// ActiveAccounts counts the distinct accounts with a session used since
	// the given time; DatabaseSize is the database size in bytes; RecentShares
	// lists up to limit share links created since the given time, newest
	// first. A nil function or a failed call shows "unavailable" in the
	// report and never stops it.
	ActiveAccounts func(ctx context.Context, since time.Time) (int, error)
	DatabaseSize   func(ctx context.Context) (int64, error)
	RecentShares   func(ctx context.Context, since time.Time, limit int) ([]Shared, error)
	// Logger defaults to slog.Default().
	Logger *slog.Logger
}

// maxShared is how many share links the report lists.
const maxShared = 5

// SendNow snapshots and resets the counters and mails
// the report: every day, also when the window holds no trigger.
func (r *Reporter) SendNow(ctx context.Context) error {
	s := r.Counters.SnapshotAndReset()
	s.ShowLoginMail = r.LoginMail
	if r.ShareTotal != nil {
		s.ShowShares = true
		n, err := r.ShareTotal(ctx)
		if err != nil {
			n = -1 // the lines say "unavailable"; the report still goes out
		}
		s.SharesTotal = n
	}
	s.ServerName = r.Name
	if r.ActiveAccounts != nil {
		if n, err := r.ActiveAccounts(ctx, s.Since); err == nil {
			s.Active = Reading{Value: int64(n), OK: true}
		}
	}
	if r.DatabaseSize != nil {
		if n, err := r.DatabaseSize(ctx); err == nil {
			s.DBSize = Reading{Value: n, OK: true}
		}
	}
	if s.ShowShares && r.RecentShares != nil {
		if list, err := r.RecentShares(ctx, s.Since, maxShared); err == nil {
			s.SharedOK = true
			for _, x := range list {
				url := x.Code // without a share host only the code is known
				if r.ShareHost != "" {
					url = "https://" + r.ShareHost + "/" + x.Code
				}
				s.Shared = append(s.Shared, SharedItem{Kind: x.Kind, Title: x.Title, PodcastTitle: x.PodcastTitle, URL: url})
			}
		}
	}
	now := r.Now()
	subject, body := Format(s, r.Version, now, r.Started)
	err := r.Mailer.Send(ctx, mailer.Message{
		To: r.To, Subject: subject, Text: body,
		IdempotencyKey: "server-report-" + now.UTC().Format("2006-01-02"),
	})
	if err != nil {
		// Keep the window: the next run reports it (under its own day's key).
		r.Counters.Merge(s) // the share lines are read again next time
	}
	return err
}

// Run sends the report every day at Hour until ctx ends. A failed send is
// logged as a fixed category and status; its counts stay for the next run.
func (r *Reporter) Run(ctx context.Context) {
	after := r.After
	if after == nil {
		after = time.After
	}
	logger := r.Logger
	if logger == nil {
		logger = slog.Default()
	}
	for {
		now := r.Now()
		select {
		case <-ctx.Done():
			return
		case <-after(NextRun(now, r.Hour).Sub(now)):
		}
		if err := r.SendNow(ctx); err != nil && ctx.Err() == nil {
			attrs := []any{}
			var me *mailer.Error
			if errors.As(err, &me) {
				attrs = append(attrs, "kind", me.Kind, "status", me.Status)
			}
			logger.Warn("server report send failed", attrs...)
		}
	}
}

// noControl drops control characters (the URL is never cut or rewritten).
func noControl(r rune) rune {
	if unicode.IsControl(r) {
		return -1
	}
	return r
}
