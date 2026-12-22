-- Minimum app build (T9 of odd/tasks/launch-fixes.md): per platform, the lowest
-- app build the server still serves (the maintainer sets it in the backoffice;
-- below it /v1 answers 426 upgrade_required) and the highest build any app has
-- sent in X-App-Build (the safety cap: the backoffice refuses a minimum above
-- it, so a typo cannot lock every user out). Additive only: one new table,
-- nothing existing is touched, so the previous server binary keeps working
-- against this database and a rollback needs no down migration.
--
-- The table holds two numbers per platform and nothing about who sent a build:
-- no user, device or IP, and no foreign key to any app table. min_build 0 means
-- no minimum; a platform without a row has none either. highest_seen only ever
-- goes up (the server writes it only when a higher build arrives). The last
-- CHECK is the cap, enforced here as well as in the Go store (SetMinBuild), so
-- a hand-written row cannot break it. The platforms are the five the apps run
-- on, as in announcements.

CREATE TABLE IF NOT EXISTS app_build_limits (
    platform     text PRIMARY KEY CHECK (platform IN ('ios', 'android', 'macos', 'windows', 'linux')),
    min_build    integer NOT NULL DEFAULT 0 CHECK (min_build >= 0),
    highest_seen integer NOT NULL DEFAULT 0 CHECK (highest_seen >= 0),
    min_set_at   timestamptz,
    CHECK (min_build = 0 OR min_build <= highest_seen)
);
