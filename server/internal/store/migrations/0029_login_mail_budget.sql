-- Login email budget (S9-S11 of odd/tasks/launch-fixes.md): the most login code
-- emails the whole server sends per UTC day, set from the backoffice and read by
-- every code reservation, so a change applies without a redeploy. Additive only:
-- one new table and one column with a constant default, nothing existing is
-- rewritten or dropped, so the previous server binary keeps working against this
-- database (its inserts take the default) and a rollback needs no down migration.
--
-- login_mail_settings is a single row (the boolean primary key allows only
-- `true`); no row means the default of 80. warn_alert_day and cap_alert_day are
-- the UTC days whose "80 % reached" and "cap reached" emails were already
-- claimed, so each goes out once a day even across restarts and replicas. The
-- table holds numbers and dates, nothing about anyone.
--
-- login_codes.mail_counted says whether the code's email counts against the
-- budget: true for every code (an email is sent for each reservation), false
-- for a code that sends none (the review account) and for a code whose send
-- failed (VoidLoginCode clears it, giving the slot back). The daily count reads
-- rows created since UTC midnight through the existing created_at index; rows
-- are kept 24 hours, so every row of the current UTC day is still there.

CREATE TABLE IF NOT EXISTS login_mail_settings (
    id             boolean PRIMARY KEY DEFAULT true CHECK (id),
    daily_cap      integer NOT NULL DEFAULT 80 CHECK (daily_cap BETWEEN 1 AND 100000),
    warn_alert_day date,
    cap_alert_day  date,
    updated_at     timestamptz
);

ALTER TABLE login_codes ADD COLUMN IF NOT EXISTS mail_counted boolean NOT NULL DEFAULT true;
