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
-- checks are the same rules as the Go validation (store.Announcement.Validate,
-- which runs first): SQL is a way to publish until the backoffice exists, so
-- the table refuses whatever Validate refuses. Two helper functions express
-- what a CHECK cannot (no subqueries): lists without repeats, and language
-- codes one by one.

CREATE SCHEMA IF NOT EXISTS admin;

-- True when the array has no repeated element.
CREATE OR REPLACE FUNCTION admin.is_set(a text[]) RETURNS boolean
    LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
    AS $$ SELECT cardinality(a) = (SELECT count(DISTINCT x) FROM unnest(a) AS x) $$;

-- True when every element is a lower-case language code of 2 or 3 letters.
CREATE OR REPLACE FUNCTION admin.are_language_codes(a text[]) RETURNS boolean
    LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
    AS $$ SELECT NOT EXISTS (SELECT 1 FROM unnest(a) AS x WHERE x IS NULL OR x !~ '^[a-z]{2,3}$') $$;

-- Text of 1 to n characters that is not only white space. White space is the
-- set of Go's unicode.IsSpace written out (\t \n \v \f \r, space, U+0085,
-- U+00A0, U+1680, U+2000 to U+200A, U+2028, U+2029, U+202F, U+205F, U+3000),
-- so the rule depends on no locale or Unicode table; the Go validation uses the
-- same code points.
CREATE OR REPLACE FUNCTION admin.is_text(t text, n integer) RETURNS boolean
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$ SELECT t IS NULL OR (char_length(t) BETWEEN 1 AND n
        AND t !~ '^[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]*$') $$;

CREATE TABLE IF NOT EXISTS admin.announcements (
    id         text PRIMARY KEY CHECK (char_length(id) <= 64 AND id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
    kind       text NOT NULL CHECK (kind IN ('maintenance', 'outage', 'feature', 'update', 'info')),
    critical   boolean NOT NULL DEFAULT false,
    starts_at  timestamptz NOT NULL,
    ends_at    timestamptz NOT NULL,
    title_en   text NOT NULL CHECK (admin.is_text(title_en, 80)),
    body_en    text NOT NULL CHECK (admin.is_text(body_en, 500)),
    title_es   text CHECK (admin.is_text(title_es, 80)),
    body_es    text CHECK (admin.is_text(body_es, 500)),
    title_ca   text CHECK (admin.is_text(title_ca, 80)),
    body_ca    text CHECK (admin.is_text(body_ca, 500)),
    -- The same expression as announcementLink in store/announcements.go: scheme
    -- https (any case), a host (a name, or an IPv6 literal in brackets), an optional port of 1 to 5 digits, no
    -- credentials, then only printable ASCII URL characters with every % a
    -- two-digit escape (anything else must be percent-encoded).
    link       text CHECK (octet_length(link) <= 2048
                           AND link ~ '^[Hh][Tt][Tt][Pp][Ss]://(([A-Za-z0-9._~!$&''()*+,;=-]|%[0-9A-Fa-f]{2})+|\[[0-9A-Fa-f:.]+\])(:[0-9]{1,5})?([/?#]([]A-Za-z0-9._~:/?#[@!$&''()*+,;=-]|%[0-9A-Fa-f]{2})*)?$'),
    platforms  text[] NOT NULL DEFAULT '{}' CHECK (platforms <@ ARRAY['ios', 'android', 'macos', 'windows', 'linux'] AND admin.is_set(platforms)),
    min_build  integer CHECK (min_build >= 1),
    max_build  integer CHECK (max_build >= 1),
    languages  text[] NOT NULL DEFAULT '{}' CHECK (cardinality(languages) <= 20 AND admin.are_language_codes(languages) AND admin.is_set(languages)),
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    CHECK (ends_at > starts_at),
    CHECK (min_build IS NULL OR max_build IS NULL OR min_build <= max_build),
    CHECK ((title_es IS NULL) = (body_es IS NULL)),
    CHECK ((title_ca IS NULL) = (body_ca IS NULL))
);
