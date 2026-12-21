-- Share links (D55, S4 of odd/tasks/share-links.md): one public record per
-- shared item (an episode, a podcast or a radio station), behind
-- https://share.blackholecast.com/<code>. Additive only: one new table, nothing
-- existing is touched, so the previous server binary keeps working against this
-- database and a rollback needs no down migration.
--
-- The table holds public information about the item and nothing about who
-- shared it: no user, device or IP, and no foreign key to users or to any sync
-- table (deleting an account leaves it alone, because it holds nothing of the
-- account). identity_hash is the SHA-256 of the identity, the kind plus what
-- names the item (episode: feed URL and GUID; podcast: feed URL; radio: station
-- id, as store.Share.Identity says): the same item always has the same code, and
-- a second share only refreshes the metadata. It is the digest, not the text,
-- that is unique: an episode at the legal limits has an identity of about 3 KB,
-- more than a btree index entry can hold (about 2.7 KB). Empty text means "not applicable to this kind". The lengths are
-- those the API validates (title and podcast_title 200 characters, description
-- 300, URLs 2048 bytes, episode GUID 1024 bytes, podcast GUID 200 bytes), as a second line of defence.

CREATE TABLE IF NOT EXISTS shares (
    code          text PRIMARY KEY CHECK (code ~ '^[a-z0-9]{8,10}$'),
    identity_hash bytea NOT NULL UNIQUE CHECK (octet_length(identity_hash) = 32),
    kind          text NOT NULL CHECK (kind IN ('episode', 'podcast', 'radio')),
    feed_url      text NOT NULL DEFAULT '' CHECK (octet_length(feed_url) <= 2048),
    episode_guid  text NOT NULL DEFAULT '' CHECK (octet_length(episode_guid) <= 1024),
    podcast_guid  text NOT NULL DEFAULT '' CHECK (octet_length(podcast_guid) <= 200),
    station_id    text NOT NULL DEFAULT '' CHECK (char_length(station_id) <= 80),
    title         text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
    podcast_title text NOT NULL DEFAULT '' CHECK (char_length(podcast_title) <= 200),
    image_url     text NOT NULL DEFAULT '' CHECK (octet_length(image_url) <= 2048),
    description   text NOT NULL DEFAULT '' CHECK (char_length(description) <= 300),
    created_at    timestamptz NOT NULL,
    updated_at    timestamptz NOT NULL
);
