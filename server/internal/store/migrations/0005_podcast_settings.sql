-- Per-podcast playback settings (S10, S18): one item per (user, feed URL),
-- merged like every synced item (S19). speed is NULL when the podcast uses the
-- global speed, else 0.5 to 3.0 in 0.1 steps (numeric, never a binary float);
-- the skip columns are seconds. The ranges are checked here as a last line of
-- defence; the API validates them first. Everything goes with the user
-- (ON DELETE CASCADE).

CREATE TABLE sync_podcast_settings (
    user_id            uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    feed_url           text NOT NULL,
    speed              numeric(2,1) CHECK (speed BETWEEN 0.5 AND 3.0),
    skip_intro_seconds integer NOT NULL CHECK (skip_intro_seconds BETWEEN 0 AND 180 AND skip_intro_seconds % 5 = 0),
    skip_outro_seconds integer NOT NULL CHECK (skip_outro_seconds BETWEEN 0 AND 180 AND skip_outro_seconds % 5 = 0),
    updated_at         bigint NOT NULL,
    device_id          text COLLATE "C" NOT NULL,
    seq                bigint NOT NULL,
    PRIMARY KEY (user_id, feed_url)
);
CREATE INDEX sync_podcast_settings_seq_idx ON sync_podcast_settings (user_id, seq);
