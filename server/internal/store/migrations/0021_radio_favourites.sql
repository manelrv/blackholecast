-- Favourite radio stations (live radio D52, S4.2). Additive only: one new
-- table, nothing existing is touched (no ALTER, UPDATE, DELETE or rewrite of
-- rows), so the previous server binary keeps working against this database,
-- and a rollback needs no down migration. One table per migration (see 0015).
--
-- One row per (user, station id). The row keeps a snapshot of the station
-- (name, stream URL, logo, country, languages, HLS flag) so a favourite
-- survives the station leaving radio-browser. station_id is the radio-browser
-- stationuuid or a curated 'curated:<slug>' id; the server does not check it
-- against the catalogue. favicon and country_code are NULL when unknown.
-- position is the place in the user's list (0 first); removing a favourite is
-- a tombstone (removed), kept so the change reaches the other devices. Rows
-- are never deleted except with the user (ON DELETE CASCADE). The checks are
-- defence in depth, the API validates first.

CREATE TABLE sync_radio_favourites (
    user_id      uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    station_id   text NOT NULL CHECK (char_length(station_id) BETWEEN 1 AND 128),
    name         text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 200),
    stream_url   text NOT NULL CHECK (octet_length(stream_url) BETWEEN 1 AND 2048),
    favicon      text CHECK (octet_length(favicon) <= 2048),
    country_code text CHECK (country_code ~ '^[A-Z]{2}$'),
    languages    text[] NOT NULL,
    hls          boolean NOT NULL,
    position     bigint NOT NULL CHECK (position >= 0),
    removed      boolean NOT NULL,
    updated_at   bigint NOT NULL,
    device_id    text COLLATE "C" NOT NULL,
    seq          bigint NOT NULL,
    PRIMARY KEY (user_id, station_id)
);
CREATE INDEX sync_radio_favourites_seq_idx ON sync_radio_favourites (user_id, seq);
