package store

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"net"
	"net/url"
	"strings"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Postgres is the Postgres-backed Store.
type Postgres struct{ pool *pgxpool.Pool }

var _ Store = (*Postgres)(nil)

// Open connects, then applies pending migrations (see migrate). Errors never
// include the URL or any connection detail: they can end up in logs.
func Open(ctx context.Context, url string) (*Postgres, error) {
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, errors.New("store: DATABASE_URL is not a valid connection URL")
	}
	// Default pool size, unless the URL sets pool_max_conns itself.
	if !hasExplicitPoolMaxConns(url) {
		cfg.MaxConns = 10
	}
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, errors.New("store: cannot create the connection pool")
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		return nil, fmt.Errorf("store: cannot reach the database: %s", reason(err))
	}
	if err := migrate(ctx, pool, migrationFiles, "migrations"); err != nil {
		pool.Close()
		return nil, err
	}
	p := &Postgres{pool: pool}
	if _, err := p.PurgeLoginCodes(ctx, time.Now().Add(-LoginCodeRetention)); err != nil {
		pool.Close()
		return nil, fmt.Errorf("store: start-up purge failed: %s", reason(err))
	}
	return p, nil
}

// Close releases the connections.
func (p *Postgres) Close() { p.pool.Close() }

// reason reduces a driver error to a fixed category (the SQLSTATE for a
// database error; timeout, canceled, dns lookup failed, connection refused,
// tls failure or a generic one otherwise), so no
// host, user, value or SQL text is ever surfaced.
func reason(err error) string {
	var pg *pgconn.PgError
	switch {
	case errors.As(err, &pg):
		return "sqlstate " + pg.Code
	case errors.Is(err, context.DeadlineExceeded):
		return "timeout"
	case errors.Is(err, context.Canceled):
		return "canceled"
	}
	var (
		dns     *net.DNSError
		unknown x509.UnknownAuthorityError
		host    x509.HostnameError
		invalid x509.CertificateInvalidError
		record  tls.RecordHeaderError
		verify  *tls.CertificateVerificationError
		alert   tls.AlertError
	)
	switch {
	case errors.As(err, &dns):
		return "dns lookup failed"
	case errors.Is(err, syscall.ECONNREFUSED):
		return "connection refused"
	case errors.As(err, &unknown), errors.As(err, &host), errors.As(err, &invalid),
		errors.As(err, &record), errors.As(err, &verify), errors.As(err, &alert):
		return "tls failure"
	}
	return "connection or protocol error"
}

// dbError is what the Store methods return for unexpected database failures.
type dbError struct{ op, why string }

func (e *dbError) Error() string { return "store: " + e.op + ": " + e.why }

func fail(op string, err error) error {
	var pg *pgconn.PgError
	if errors.As(err, &pg) && pg.Code == "22P02" { // malformed uuid: no such row
		return ErrNotFound
	}
	return &dbError{op: op, why: reason(err)}
}

// inTx runs fn in a transaction. fn returns whether to commit and the result
// error, so a rejected attempt (wrong code) can still persist its counter.
func (p *Postgres) inTx(ctx context.Context, op string, fn func(tx pgx.Tx) (commit bool, err error)) error {
	// READ COMMITTED explicitly: the per-email lock-then-count (and the row
	// re-reads under locks) rely on each statement seeing what committed while
	// it waited, whatever default_transaction_isolation the database has.
	tx, err := p.pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.ReadCommitted})
	if err != nil {
		return fail(op, err)
	}
	defer tx.Rollback(context.Background()) //nolint:errcheck // no-op after Commit
	commit, ferr := fn(tx)
	if commit {
		if err := tx.Commit(ctx); err != nil {
			return fail(op, err)
		}
	}
	return ferr
}

func (p *Postgres) ReserveLoginCode(ctx context.Context, c NewLoginCode, lim RateLimit) (int64, error) {
	var id int64
	err := p.inTx(ctx, "reserve login code", func(tx pgx.Tx) (bool, error) {
		if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", c.Email); err != nil {
			return false, fail("reserve login code", err)
		}
		var n int
		var oldest *time.Time
		if err := tx.QueryRow(ctx,
			"SELECT count(*), min(created_at) FROM login_codes WHERE email = $1 AND created_at > $2",
			c.Email, c.Now.Add(-lim.Window)).Scan(&n, &oldest); err != nil {
			return false, fail("reserve login code", err)
		}
		if n >= lim.Max && oldest != nil {
			return false, &RateLimitedError{RetryAfter: oldest.Add(lim.Window).Sub(c.Now)}
		}
		if c.DayMax > 0 { // the per-address daily cap: same answer as the hourly one
			if err := tx.QueryRow(ctx,
				"SELECT count(*), min(created_at) FROM login_codes WHERE email = $1 AND created_at > $2",
				c.Email, c.Now.Add(-LoginCodeRetention)).Scan(&n, &oldest); err != nil {
				return false, fail("reserve login code", err)
			}
			if n >= c.DayMax && oldest != nil {
				return false, &RateLimitedError{RetryAfter: oldest.Add(LoginCodeRetention).Sub(c.Now)}
			}
		}
		if !c.NoMail {
			// The global budget: one lock for every change of the per-day
			// counter, held to the commit, so the check below sees every
			// reservation that committed before this one and none can slip in
			// between the check and the increment. The day is the one of this
			// request's own timestamp. Lock order: address, then this.
			if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock($1)", loginMailLockKey); err != nil {
				return false, fail("reserve login code", err)
			}
			day := ShareDay(c.Now)
			var used, limit int
			if err := tx.QueryRow(ctx,
				"SELECT COALESCE((SELECT sent FROM login_mail_days WHERE day = $1), 0), COALESCE((SELECT daily_cap FROM login_mail_settings), $2)",
				day, DefaultLoginMailDailyCap).Scan(&used, &limit); err != nil {
				return false, fail("reserve login code", err)
			}
			if used >= limit {
				return false, &LoginMailLimitError{Used: used, Cap: limit}
			}
			if _, err := tx.Exec(ctx,
				"INSERT INTO login_mail_days (day, sent) VALUES ($1, 1) ON CONFLICT (day) DO UPDATE SET sent = login_mail_days.sent + 1", day); err != nil {
				return false, fail("reserve login code", err)
			}
		}
		if _, err := tx.Exec(ctx, "UPDATE login_codes SET void = true WHERE email = $1 AND NOT void", c.Email); err != nil {
			return false, fail("reserve login code", err)
		}
		if err := tx.QueryRow(ctx,
			"INSERT INTO login_codes (email, salt, code_hash, created_at, expires_at, active, mail_counted) VALUES ($1, $2, $3, $4, $5, false, $6) RETURNING id",
			c.Email, c.Salt, c.Hash, c.Now, c.Expires, !c.NoMail).Scan(&id); err != nil {
			return false, fail("reserve login code", err)
		}
		return true, nil
	})
	return id, err
}

func (p *Postgres) ActivateLoginCode(ctx context.Context, id int64) error {
	// A newer reservation voids this row, so "not void" is "not superseded".
	if _, err := p.pool.Exec(ctx, "UPDATE login_codes SET active = true WHERE id = $1 AND NOT void", id); err != nil {
		return fail("activate login code", err)
	}
	return nil
}

func (p *Postgres) PurgeLoginCodes(ctx context.Context, olderThan time.Time) (int64, error) {
	tag, err := p.pool.Exec(ctx, "DELETE FROM login_codes WHERE created_at < $1", olderThan)
	if err != nil {
		return 0, fail("purge login codes", err)
	}
	return tag.RowsAffected(), nil
}

// VoidLoginCode makes the code unusable and, when its mail was counted, takes
// that mail off the counter of the UTC day it was counted on (the day of its
// created_at). The global lock comes first, as in ReserveLoginCode, and
// mail_counted is read under it, so a second void takes nothing off again.
func (p *Postgres) VoidLoginCode(ctx context.Context, id int64) error {
	return p.inTx(ctx, "void login code", func(tx pgx.Tx) (bool, error) {
		if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock($1)", loginMailLockKey); err != nil {
			return false, fail("void login code", err)
		}
		var counted bool
		var day time.Time
		err := tx.QueryRow(ctx,
			"UPDATE login_codes o SET void = true, mail_counted = false FROM login_codes s WHERE o.id = $1 AND s.id = o.id RETURNING s.mail_counted, (s.created_at AT TIME ZONE 'UTC')::date",
			id).Scan(&counted, &day)
		if errors.Is(err, pgx.ErrNoRows) {
			return false, nil
		}
		if err != nil {
			return false, fail("void login code", err)
		}
		if counted {
			if _, err := tx.Exec(ctx, "UPDATE login_mail_days SET sent = greatest(sent - 1, 0) WHERE day = $1", day); err != nil {
				return false, fail("void login code", err)
			}
		}
		return true, nil
	})
}

func (p *Postgres) SignIn(ctx context.Context, in SignInParams) (User, error) {
	var u User
	err := p.inTx(ctx, "sign in", func(tx pgx.Tx) (bool, error) {
		if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", in.Email); err != nil {
			return false, fail("sign in", err)
		}
		var id int64
		var salt, hash []byte
		var attempts int
		var expires time.Time
		err := tx.QueryRow(ctx,
			"SELECT id, salt, code_hash, attempts, expires_at FROM login_codes WHERE email = $1 AND active AND NOT void ORDER BY id DESC LIMIT 1 FOR UPDATE",
			in.Email).Scan(&id, &salt, &hash, &attempts, &expires)
		switch {
		case errors.Is(err, pgx.ErrNoRows):
			return false, ErrInvalidCode
		case err != nil:
			return false, fail("sign in", err)
		case !expires.After(in.Now):
			return false, ErrCodeExpired
		case attempts >= in.MaxAttempts:
			return false, ErrTooManyAttempts
		case !in.Check(salt, hash):
			if _, err := tx.Exec(ctx, "UPDATE login_codes SET attempts = attempts + 1 WHERE id = $1", id); err != nil {
				return false, fail("sign in", err)
			}
			if attempts+1 >= in.MaxAttempts {
				return true, ErrTooManyAttempts
			}
			return true, ErrInvalidCode
		}
		if _, err := tx.Exec(ctx, "UPDATE login_codes SET void = true WHERE id = $1", id); err != nil {
			return false, fail("sign in", err)
		}
		if err := tx.QueryRow(ctx,
			`INSERT INTO users (email, created_at) VALUES ($1, $2)
			 ON CONFLICT (email) DO UPDATE SET email = EXCLUDED.email
			 RETURNING id, email, created_at, (xmax = 0)`, in.Email, in.Now).Scan(&u.ID, &u.Email, &u.CreatedAt, &u.Created); err != nil {
			return false, fail("sign in", err)
		}
		u.CreatedAt = u.CreatedAt.UTC()
		// Housekeeping: drop this user's sessions whose refresh token is gone.
		if _, err := tx.Exec(ctx,
			`DELETE FROM sessions WHERE user_id = $1 AND NOT EXISTS (
			   SELECT 1 FROM refresh_tokens r WHERE r.session_id = sessions.id AND r.used_at IS NULL AND r.expires_at > $2)`,
			u.ID, in.Now); err != nil {
			return false, fail("sign in", err)
		}
		var sid string
		if err := tx.QueryRow(ctx,
			`INSERT INTO sessions (user_id, device_name, access_hash, access_expires_at, created_at, last_used_at)
			 VALUES ($1, $2, $3, $4, $5, $5) RETURNING id`,
			u.ID, in.DeviceName, in.Tokens.AccessHash, in.Tokens.AccessExpires, in.Now).Scan(&sid); err != nil {
			return false, fail("sign in", err)
		}
		if _, err := tx.Exec(ctx, "INSERT INTO refresh_tokens (hash, session_id, expires_at) VALUES ($1, $2, $3)",
			in.Tokens.RefreshHash, sid, in.Tokens.RefreshExpires); err != nil {
			return false, fail("sign in", err)
		}
		return true, nil
	})
	if err != nil {
		return User{}, err
	}
	return u, nil
}

// Lock order everywhere: user -> session -> refresh tokens. Refresh finds the
// session through the token without locking the token, locks the session, and
// only then re-reads the token under that lock, so concurrent rotations and
// reuse revocations of one session serialize instead of deadlocking or losing
// a revocation.
func (p *Postgres) Refresh(ctx context.Context, old []byte, next Tokens, now time.Time) (User, error) {
	var u User
	err := p.inTx(ctx, "refresh", func(tx pgx.Tx) (bool, error) {
		var sid string
		err := tx.QueryRow(ctx, "SELECT session_id FROM refresh_tokens WHERE hash = $1", old).Scan(&sid)
		if errors.Is(err, pgx.ErrNoRows) {
			return false, ErrInvalidToken
		}
		if err != nil {
			return false, fail("refresh", err)
		}
		var prev []byte
		var rotatedAt *time.Time
		err = tx.QueryRow(ctx, "SELECT prev_refresh_hash, rotated_at FROM sessions WHERE id = $1 FOR UPDATE", sid).Scan(&prev, &rotatedAt)
		if errors.Is(err, pgx.ErrNoRows) { // revoked meanwhile
			return false, ErrInvalidToken
		}
		if err != nil {
			return false, fail("refresh", err)
		}
		var used bool
		var expires time.Time
		err = tx.QueryRow(ctx, "SELECT used_at IS NOT NULL, expires_at FROM refresh_tokens WHERE hash = $1 AND session_id = $2", old, sid).
			Scan(&used, &expires)
		switch {
		case errors.Is(err, pgx.ErrNoRows):
			return false, ErrInvalidToken
		case err != nil:
			return false, fail("refresh", err)
		case !expires.After(now):
			// Checked before reuse: an expired token, used or not, is just
			// refused; it never revokes a live session.
			return false, ErrInvalidToken
		case used:
			if rotatedAt != nil && bytes.Equal(prev, old) && now.Sub(*rotatedAt) < RefreshGrace {
				// The token of the last rotation, replayed right after it: a
				// retry (lost response, parallel refresh), refused but not theft.
				return false, ErrInvalidToken
			}
			// Theft: revoke the whole session (and commit that).
			if _, err := tx.Exec(ctx, "DELETE FROM sessions WHERE id = $1", sid); err != nil {
				return false, fail("refresh", err)
			}
			return true, ErrInvalidToken
		}
		if _, err := tx.Exec(ctx, "UPDATE refresh_tokens SET used_at = $2 WHERE hash = $1", old, now); err != nil {
			return false, fail("refresh", err)
		}
		if _, err := tx.Exec(ctx, "DELETE FROM refresh_tokens WHERE session_id = $1 AND expires_at <= $2", sid, now); err != nil {
			return false, fail("refresh", err)
		}
		if _, err := tx.Exec(ctx, "INSERT INTO refresh_tokens (hash, session_id, expires_at) VALUES ($1, $2, $3)",
			next.RefreshHash, sid, next.RefreshExpires); err != nil {
			return false, fail("refresh", err)
		}
		if err := tx.QueryRow(ctx,
			`WITH s AS (UPDATE sessions SET access_hash = $2, access_expires_at = $3, last_used_at = $4,
			                            prev_refresh_hash = $5, rotated_at = $4
			            WHERE id = $1 RETURNING user_id)
			 SELECT u.id, u.email, u.created_at FROM users u JOIN s ON s.user_id = u.id`,
			sid, next.AccessHash, next.AccessExpires, now, old).Scan(&u.ID, &u.Email, &u.CreatedAt); err != nil {
			return false, fail("refresh", err)
		}
		u.CreatedAt = u.CreatedAt.UTC()
		return true, nil
	})
	if err != nil {
		return User{}, err
	}
	return u, nil
}

func (p *Postgres) Authenticate(ctx context.Context, access []byte, now time.Time) (Session, error) {
	var s Session
	var last time.Time
	err := p.pool.QueryRow(ctx,
		"SELECT id, user_id, last_used_at FROM sessions WHERE access_hash = $1 AND access_expires_at > $2", access, now).
		Scan(&s.ID, &s.UserID, &last)
	if errors.Is(err, pgx.ErrNoRows) {
		return Session{}, ErrInvalidToken
	}
	if err != nil {
		return Session{}, fail("authenticate", err)
	}
	if last.Before(now.Add(-5 * time.Minute)) { // coarse "last use", not a write per request
		if _, err := p.pool.Exec(ctx, "UPDATE sessions SET last_used_at = $2 WHERE id = $1", s.ID, now); err != nil {
			return Session{}, fail("authenticate", err)
		}
	}
	return s, nil
}

func (p *Postgres) ActiveUsersSince(ctx context.Context, since time.Time) (int, error) {
	var n int
	if err := p.pool.QueryRow(ctx, "SELECT count(DISTINCT user_id) FROM sessions WHERE last_used_at >= $1", since).Scan(&n); err != nil {
		return 0, fail("count active users", err)
	}
	return n, nil
}

var _ Pinger = (*Postgres)(nil)

// Ping checks that the database answers (one round trip on a pooled
// connection).
func (p *Postgres) Ping(ctx context.Context) error {
	if err := p.pool.Ping(ctx); err != nil {
		return fail("ping", err)
	}
	return nil
}

var _ DatabaseSizer = (*Postgres)(nil)

// DatabaseSize is pg_database_size of the connected database.
func (p *Postgres) DatabaseSize(ctx context.Context) (int64, error) {
	var n int64
	if err := p.pool.QueryRow(ctx, "SELECT pg_database_size(current_database())").Scan(&n); err != nil {
		return 0, fail("database size", err)
	}
	return n, nil
}

func (p *Postgres) Logout(ctx context.Context, sessionID string) error {
	// Deleting the session row takes its lock first; the cascade then removes
	// its refresh tokens: session -> refresh tokens, like Refresh.
	if _, err := p.pool.Exec(ctx, "DELETE FROM sessions WHERE id = $1", sessionID); err != nil {
		return fail("logout", err)
	}
	return nil
}

func (p *Postgres) GetUser(ctx context.Context, id string) (User, error) {
	var u User
	err := p.pool.QueryRow(ctx, "SELECT id, email, created_at FROM users WHERE id = $1", id).Scan(&u.ID, &u.Email, &u.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return User{}, ErrNotFound
	}
	if err != nil {
		return User{}, fail("get user", err)
	}
	u.CreatedAt = u.CreatedAt.UTC()
	return u, nil
}

func (p *Postgres) DeleteUser(ctx context.Context, id string) error {
	return p.inTx(ctx, "delete user", func(tx pgx.Tx) (bool, error) {
		// Lock order: per-email advisory lock (as SignIn and ReserveLoginCode
		// take it) -> user -> sessions -> refresh tokens. The email is read
		// unlocked to know which lock to take, then the user is re-read under
		// FOR UPDATE: it may have been deleted while we waited.
		var email string
		err := tx.QueryRow(ctx, "SELECT email FROM users WHERE id = $1", id).Scan(&email)
		if errors.Is(err, pgx.ErrNoRows) {
			return false, ErrNotFound
		}
		if err != nil {
			return false, fail("delete user", err)
		}
		if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", email); err != nil {
			return false, fail("delete user", err)
		}
		err = tx.QueryRow(ctx, "SELECT email FROM users WHERE id = $1 FOR UPDATE", id).Scan(&email)
		if errors.Is(err, pgx.ErrNoRows) {
			return false, ErrNotFound
		}
		if err != nil {
			return false, fail("delete user", err)
		}
		// Sessions first, their refresh tokens go by cascade; the synced tables
		// will go by ON DELETE CASCADE too. Login codes are keyed by email.
		if _, err := tx.Exec(ctx, "DELETE FROM sessions WHERE user_id = $1", id); err != nil {
			return false, fail("delete user", err)
		}
		if _, err := tx.Exec(ctx, "DELETE FROM users WHERE id = $1", id); err != nil {
			return false, fail("delete user", err)
		}
		if _, err := tx.Exec(ctx, "DELETE FROM login_codes WHERE email = $1", email); err != nil {
			return false, fail("delete user", err)
		}
		return true, nil
	})
}

// hasExplicitPoolMaxConns reports whether the connection string itself sets
// pool_max_conns, judged from its parsed form: for a URL, the decoded query
// keys (so an encoded key counts and text inside the password or another value
// does not); for a keyword/value string, the parsed keys.
func hasExplicitPoolMaxConns(connString string) bool {
	if strings.HasPrefix(connString, "postgres://") || strings.HasPrefix(connString, "postgresql://") {
		u, err := url.Parse(connString)
		if err != nil {
			return false
		}
		_, ok := u.Query()["pool_max_conns"]
		return ok
	}
	return dsnKeys(connString)["pool_max_conns"]
}

const dsnSpace = " \t\n\r\v\f"

// dsnKeys returns the keys of a libpq keyword/value connection string
// (`key=value key = 'quoted value with \' escapes'`).
func dsnKeys(s string) map[string]bool {
	keys := map[string]bool{}
	for {
		s = strings.TrimLeft(s, dsnSpace)
		eq := strings.IndexByte(s, '=')
		if s == "" || eq < 0 {
			return keys
		}
		keys[strings.TrimSpace(s[:eq])] = true
		s = strings.TrimLeft(s[eq+1:], dsnSpace)
		if strings.HasPrefix(s, "'") {
			j := 1
			for j < len(s) && s[j] != '\'' {
				if s[j] == '\\' && j+1 < len(s) {
					j++
				}
				j++
			}
			if j >= len(s) {
				return keys
			}
			s = s[j+1:]
			continue
		}
		j := 0
		for j < len(s) && !strings.ContainsRune(dsnSpace, rune(s[j])) {
			if s[j] == '\\' && j+1 < len(s) {
				j++
			}
			j++
		}
		s = s[j:]
	}
}
