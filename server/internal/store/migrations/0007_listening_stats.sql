-- Listening statistics (S3): the time one device listened to one podcast on
-- one local day, one item per (user, day, feed URL, device), merged like every
-- synced item (S19). Only the owning device writes its rows, so plain
-- last-write-wins by (updated_at, device_id) is safe. day is YYYY-MM-DD (the
-- API checks it is a real date from 2000-01-01 to 9999-12-31); the counters
-- are milliseconds, 0 to 2^53-1 (the API bound; bigint holds it). Rows are
-- never deleted except with the user (ON DELETE CASCADE). Additive: nothing
-- existing is touched.

CREATE TABLE sync_listening_stats (
    user_id        uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    day            text NOT NULL,
    feed_url       text NOT NULL,
    device_id      text COLLATE "C" NOT NULL,
    listened_ms    bigint NOT NULL CHECK (listened_ms >= 0),
    speed_saved_ms bigint NOT NULL CHECK (speed_saved_ms >= 0),
    skip_saved_ms  bigint NOT NULL CHECK (skip_saved_ms >= 0),
    updated_at     bigint NOT NULL,
    seq            bigint NOT NULL,
    PRIMARY KEY (user_id, day, feed_url, device_id)
);
CREATE INDEX sync_listening_stats_seq_idx ON sync_listening_stats (user_id, seq);
