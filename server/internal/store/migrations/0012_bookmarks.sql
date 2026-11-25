-- Bookmarks (S4): a saved moment of an episode with an optional note, one
-- synced item per (user, bookmark id), merged whole by (updated_at, device_id)
-- like every kind (S19); a deleted bookmark stays as a tombstone (removed). id
-- is the client-made UUID (the API accepts the lowercase canonical form only),
-- so several bookmarks of one episode, even at the same position, are separate
-- items. feed_url and guid name the episode (the API bounds them: feed_url at
-- most 2048 bytes, guid at most 1024). position_ms is the position in
-- milliseconds, created_at the creation time in UTC milliseconds (the API
-- clamps it to the server clock plus two minutes, like a history listened_at).
-- note may be empty. The checks are defence in depth: the position is not
-- negative and the note is at most 1000 characters (the API counts characters,
-- not bytes, and so does char_length). Additive: nothing existing is touched,
-- so a previous server binary keeps working against this database. Rows are
-- never deleted except with the user (ON DELETE CASCADE).

CREATE TABLE sync_bookmarks (
    user_id     uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    id          uuid NOT NULL,
    feed_url    text NOT NULL,
    guid        text NOT NULL,
    position_ms bigint NOT NULL CHECK (position_ms >= 0),
    note        text NOT NULL CHECK (char_length(note) <= 1000),
    created_at  bigint NOT NULL,
    removed     boolean NOT NULL,
    updated_at  bigint NOT NULL,
    device_id   text COLLATE "C" NOT NULL,
    seq         bigint NOT NULL,
    PRIMARY KEY (user_id, id)
);
CREATE INDEX sync_bookmarks_seq_idx ON sync_bookmarks (user_id, seq);
