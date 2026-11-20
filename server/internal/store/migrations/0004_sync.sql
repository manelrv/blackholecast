-- Synced items (S18, S19). Times are UTC milliseconds since the epoch.
-- Every item carries the (updated_at, device_id) pair the merge compares and
-- the per-user sequence number (seq) of the change that stored it; sync_cursors
-- holds the last number handed out. device_id is COLLATE "C" so that the
-- comparison is bytewise whatever the database locale is.
-- Everything goes with the user (ON DELETE CASCADE).

CREATE TABLE sync_cursors (
    user_id  uuid PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    last_seq bigint NOT NULL DEFAULT 0 CHECK (last_seq >= 0)
);

CREATE TABLE sync_subscriptions (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    feed_url   text NOT NULL,
    title      text NOT NULL,
    added_at   bigint NOT NULL,
    removed    boolean NOT NULL,
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL,
    PRIMARY KEY (user_id, feed_url)
);
CREATE INDEX sync_subscriptions_seq_idx ON sync_subscriptions (user_id, seq);

CREATE TABLE sync_episode_states (
    user_id     uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    feed_url    text NOT NULL,
    guid        text NOT NULL,
    position_ms bigint NOT NULL CHECK (position_ms >= 0),
    played      boolean NOT NULL,
    played_at   bigint,
    updated_at  bigint NOT NULL,
    device_id   text COLLATE "C" NOT NULL,
    seq         bigint NOT NULL,
    PRIMARY KEY (user_id, feed_url, guid)
);
CREATE INDEX sync_episode_states_seq_idx ON sync_episode_states (user_id, seq);

CREATE TABLE sync_queues (
    user_id    uuid PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    items      jsonb NOT NULL,
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL
);
CREATE INDEX sync_queues_seq_idx ON sync_queues (user_id, seq);

CREATE TABLE sync_settings (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    key        text NOT NULL,
    value      jsonb NOT NULL,
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL,
    PRIMARY KEY (user_id, key)
);
CREATE INDEX sync_settings_seq_idx ON sync_settings (user_id, seq);
