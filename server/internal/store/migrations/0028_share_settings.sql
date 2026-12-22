-- Global daily cap on new share links (S5 of odd/tasks/launch-fixes.md): the
-- most share records the whole server creates per UTC day, set from the
-- backoffice and read by every create, so a change applies without a redeploy.
-- Additive only: one new table and one index, nothing existing is touched, so
-- the previous server binary keeps working against this database and a rollback
-- needs no down migration.
--
-- A single row (the boolean primary key allows only `true`); no row means the
-- default of 1000. cap_alert_day is the UTC day whose "cap reached" email was
-- already claimed, so the alert goes out once a day even across restarts and
-- replicas. The table holds a number and a date, nothing about anyone.
--
-- The index serves the daily count (records created since UTC midnight), which
-- every new share link runs.

CREATE TABLE IF NOT EXISTS share_settings (
    id            boolean PRIMARY KEY DEFAULT true CHECK (id),
    daily_cap     integer NOT NULL DEFAULT 1000 CHECK (daily_cap BETWEEN 1 AND 100000),
    cap_alert_day date,
    updated_at    timestamptz
);

CREATE INDEX IF NOT EXISTS shares_created_at_idx ON shares (created_at);
