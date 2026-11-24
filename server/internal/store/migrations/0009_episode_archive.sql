-- Archived episodes (S3, D20), redesigned: whether the user hid an episode is
-- its own synced item, keyed by (user, feed URL, GUID), merged whole by
-- (updated_at, device_id) like every kind (S19). It must not share a record
-- with the position and played state (migration 0008 put it there as a column
-- of sync_episode_states: a whole-item merge then lets archiving overwrite a
-- newer position, and playing overwrite an archive). 0008 is deployed and
-- stays as it is; this migration drops that column, which no app ever sent
-- and which was never used, and creates the table. Rows are never deleted
-- except with the user (ON DELETE CASCADE). feed_url plus guid is at most
-- 2500 bytes (the API bound), so the key fits the btree row.

ALTER TABLE sync_episode_states DROP COLUMN archived;

CREATE TABLE sync_episode_archive (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    feed_url   text NOT NULL,
    guid       text NOT NULL,
    archived   boolean NOT NULL,
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL,
    PRIMARY KEY (user_id, feed_url, guid)
);
CREATE INDEX sync_episode_archive_seq_idx ON sync_episode_archive (user_id, seq);
