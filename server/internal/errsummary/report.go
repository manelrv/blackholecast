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
	subject = fmt.Sprintf("BlackholeCast server report %s: %d %s", date, n, noun)

	var b strings.Builder
	fmt.Fprintf(&b, "BlackholeCast server report %s\n\n", date)
	since := s.Since.UTC().Format("2006-01-02 15:04")
	switch d := now.Sub(s.Since); {
	case d < day:
		fmt.Fprintf(&b, "Window: since %s UTC (shorter than 24 h, the counters restart with the server)\n", since)
	case d >= day+time.Hour:
		fmt.Fprintf(&b, "Window: since %s UTC (longer than 24 h, it includes a report that could not be sent)\n", since)
	default:
		fmt.Fprintf(&b, "Window: last 24 h, ending %s UTC\n", now.Format("2006-01-02 15:04"))
	}
	fmt.Fprintf(&b, "Server: %s, up %s\n", version, uptime(now.Sub(started)))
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
	section(&b, "Mail send failures", s.MailFailures)
	section(&b, "Store errors", s.StoreErrors)
	if s.TokenRejections > 0 {
		fmt.Fprintf(&b, "\nApp token rejections: %d\n", s.TokenRejections)
	}
	return subject, b.String()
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
	// Logger defaults to slog.Default().
	Logger *slog.Logger
}

// SendNow snapshots and resets the counters and mails
// the report: every day, also when the window holds no trigger.
func (r *Reporter) SendNow(ctx context.Context) error {
	s := r.Counters.SnapshotAndReset()
	if r.ShareTotal != nil {
		s.ShowShares = true
		n, err := r.ShareTotal(ctx)
		if err != nil {
			n = -1 // the lines say "unavailable"; the report still goes out
		}
		s.SharesTotal = n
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
