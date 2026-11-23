-- Listening history (S3): one item per (user, feed URL, GUID), merged like
-- every synced item (S19). The title, image and enclosure columns are a
-- snapshot so the entry stays meaningful when the feed drops the episode;
-- image_url may be empty. removed is the tombstone. listened_at and
-- published_at are UTC milliseconds, duration_ms milliseconds. "Clear
-- history" is a tombstone per entry; rows are never deleted except with the
-- user (ON DELETE CASCADE).

CREATE TABLE sync_history (
    user_id       uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    feed_url      text NOT NULL,
    guid          text NOT NULL,
    listened_at   bigint NOT NULL CHECK (listened_at >= 0),
    episode_title text NOT NULL,
    podcast_title text NOT NULL,
    image_url     text NOT NULL,
    enclosure_url text NOT NULL,
    duration_ms   bigint NOT NULL CHECK (duration_ms >= 0),
    published_at  bigint CHECK (published_at >= 0),
    removed       boolean NOT NULL,
    updated_at    bigint NOT NULL,
    device_id     text COLLATE "C" NOT NULL,
    seq           bigint NOT NULL,
    PRIMARY KEY (user_id, feed_url, guid)
);
CREATE INDEX sync_history_seq_idx ON sync_history (user_id, seq);
CREATE INDEX sync_history_listened_idx ON sync_history (user_id, listened_at);
