-- Announcements (D53, S4): messages the maintainer publishes to the apps
-- (scheduled maintenance, an outage, a new feature, "update the app"). Additive
-- only: one new schema and one new table, nothing existing is touched (no
-- ALTER, UPDATE, DELETE or rewrite of rows), so the previous server binary
-- keeps working against this database, and a rollback needs no down migration.
--
-- The table is in its own schema, admin, apart from the app's tables (S4:
-- "tablas segregadas del funcionamiento de la app"): it has no link to users
-- or to any sync table, and holds nothing about who read what (S1). The app
-- only reads it, through GET /v1/announcements; the backoffice writes it.
--
-- id is the slug the app stores on the device when the user dismisses the
-- announcement, so it must not change. The announcement is current while
-- starts_at <= now < ends_at; both are required. The English text is required
-- (it is the fallback), Spanish and Catalan are optional and each is a title
-- and a body together. platforms and languages are lists, empty meaning "all";
-- min_build and max_build are inclusive and optional. link is https only. The
-- checks are defence in depth, the Go validation (store.Announcement.Validate)
-- runs first and says the same.

CREATE SCHEMA IF NOT EXISTS admin;

CREATE TABLE IF NOT EXISTS admin.announcements (
    id         text PRIMARY KEY CHECK (char_length(id) <= 64 AND id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
    kind       text NOT NULL CHECK (kind IN ('maintenance', 'outage', 'feature', 'update', 'info')),
    critical   boolean NOT NULL DEFAULT false,
    starts_at  timestamptz NOT NULL,
    ends_at    timestamptz NOT NULL,
    title_en   text NOT NULL CHECK (char_length(title_en) BETWEEN 1 AND 80),
    body_en    text NOT NULL CHECK (char_length(body_en) BETWEEN 1 AND 500),
    title_es   text CHECK (char_length(title_es) BETWEEN 1 AND 80),
    body_es    text CHECK (char_length(body_es) BETWEEN 1 AND 500),
    title_ca   text CHECK (char_length(title_ca) BETWEEN 1 AND 80),
    body_ca    text CHECK (char_length(body_ca) BETWEEN 1 AND 500),
    link       text CHECK (octet_length(link) <= 2048 AND link ~ '^https://[^/@[:space:]]+([/?#].*)?$'),
    platforms  text[] NOT NULL DEFAULT '{}' CHECK (platforms <@ ARRAY['ios', 'android', 'macos', 'windows', 'linux']),
    min_build  integer CHECK (min_build >= 1),
    max_build  integer CHECK (max_build >= 1),
    languages  text[] NOT NULL DEFAULT '{}' CHECK (cardinality(languages) <= 20 AND array_to_string(languages, ',') ~ '^([a-z]{2,3}(,[a-z]{2,3})*)?$'),
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    CHECK (ends_at > starts_at),
    CHECK (min_build IS NULL OR max_build IS NULL OR min_build <= max_build),
    CHECK ((title_es IS NULL) = (body_es IS NULL)),
    CHECK ((title_ca IS NULL) = (body_ca IS NULL))
);
