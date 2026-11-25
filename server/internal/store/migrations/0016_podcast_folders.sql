-- Podcast folders (D24): which folder a podcast is in, one synced item per
-- (user, feed URL), merged whole by (updated_at, device_id) like every kind
-- (S19). folder_id is the folder's client-made UUID, or NULL for a podcast
-- outside any folder; taking a podcast out of its folder is an update to NULL,
-- so there is no tombstone. There is deliberately no foreign key to
-- sync_folders: the two are independent facts that arrive in any order and a
-- deleted folder is a tombstone row, so a membership naming a removed or
-- unknown folder is stored as sent and read by clients as a loose podcast.
-- Additive: nothing existing is touched, so a previous server binary keeps
-- working against this database. One table per migration (see 0015). Rows are
-- never deleted except with the user (ON DELETE CASCADE).

CREATE TABLE sync_podcast_folders (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    feed_url   text NOT NULL,
    folder_id  uuid,
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL,
    PRIMARY KEY (user_id, feed_url)
);
CREATE INDEX sync_podcast_folders_seq_idx ON sync_podcast_folders (user_id, seq);
