-- Login email budget (S9-S11 of odd/tasks/launch-fixes.md): the most login code
-- emails the whole server sends per UTC day, set from the backoffice and read by
-- every code reservation, so a change applies without a redeploy. Additive only:
-- two new tables and one column with a constant default, nothing existing is
-- rewritten or dropped, so the previous server binary keeps working against this
-- database (its inserts take the default) and a rollback needs no down migration.
--
-- login_mail_settings is a single row (the boolean primary key allows only
-- `true`); no row means the default of 80. warn_alert_day and cap_alert_day are
-- the UTC days whose "80 % reached" and "cap reached" emails were already
-- claimed, so each goes out once a day even across restarts and replicas. The
-- table holds numbers and dates, nothing about anyone.
--
-- login_mail_days is the budget's own counter, one row per UTC day: the emails
-- counted that day. A reservation adds one to the day of its own request time
-- under a global advisory lock, and the cap is compared with that day's number,
-- so deleting an account, the 24 hour purge of login_codes and a request that
-- commits after midnight never change what a day has counted. The rows are
-- two small numbers a day and hold nothing about anyone.
--
-- login_codes.mail_counted says whether the code's email is counted in its
-- day: true for every code (an email is sent for each reservation), false for a
-- code that sends none (the review account) and for a code whose send failed
-- (VoidLoginCode clears it and takes one off the day the row was counted on,
-- which is the UTC day of its created_at, so a second void gives nothing back).

CREATE TABLE IF NOT EXISTS login_mail_settings (
    id             boolean PRIMARY KEY DEFAULT true CHECK (id),
    daily_cap      integer NOT NULL DEFAULT 80 CHECK (daily_cap BETWEEN 1 AND 100000),
    warn_alert_day date,
    cap_alert_day  date,
    updated_at     timestamptz
);

ALTER TABLE login_codes ADD COLUMN IF NOT EXISTS mail_counted boolean NOT NULL DEFAULT true;

CREATE TABLE IF NOT EXISTS login_mail_days (
    day  date PRIMARY KEY,
    sent integer NOT NULL DEFAULT 0 CHECK (sent >= 0)
);

-- Codes that exist before this migration were each an email: count them in
-- their UTC day. Running it again changes nothing.
INSERT INTO login_mail_days (day, sent)
SELECT (created_at AT TIME ZONE 'UTC')::date, count(*) FROM login_codes WHERE mail_counted GROUP BY 1
ON CONFLICT (day) DO NOTHING;
