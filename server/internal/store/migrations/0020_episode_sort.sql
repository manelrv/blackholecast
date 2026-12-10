-- Episode order per podcast (D45, S6). Additive only: one new table, nothing
-- existing is touched (no ALTER, UPDATE, DELETE or rewrite of rows), so the
-- previous server binary keeps working against this database, and a rollback
-- needs no down migration. The order is its own kind, with its own stamp, and
-- not a column of sync_podcast_settings: that item is merged whole by its
-- stamp and older apps write it without knowing the order.
--
-- sort: NULL means the podcast follows the default order (the synced
-- default_episode_sort setting, or oldest first for a serial podcast); else
-- 'newest', 'oldest', 'longest' or 'shortest'. The API checks the values
-- first; the check is defence in depth. Taking an order back to the default is
-- an update to NULL, so there is no tombstone. Rows are never deleted except
-- with the user (ON DELETE CASCADE). One table per migration (see 0015).

CREATE TABLE sync_episode_sorts (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    feed_url   text NOT NULL,
    sort       text CHECK (sort IN ('newest', 'oldest', 'longest', 'shortest')),
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL,
    PRIMARY KEY (user_id, feed_url)
);
CREATE INDEX sync_episode_sorts_seq_idx ON sync_episode_sorts (user_id, seq);
