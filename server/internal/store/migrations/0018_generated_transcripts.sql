-- Generated transcripts (D35, S6-S11): the transcript a device made from an
-- episode's audio, shared with the user's other devices. Two tables, both
-- additive (nothing existing is touched, so a previous server binary keeps
-- working against this database), both ON DELETE CASCADE from users.
--
-- sync_generated_transcripts is the synced metadata, one item per (user, id),
-- merged whole by (updated_at, device_id) like every kind (S19); a deleted
-- transcript stays as a tombstone (removed). id is the client-made key, the
-- lower-case hex SHA-256 of the normalized feed URL, a line feed and the GUID
-- (the API checks its form, not the derivation). feed_url and guid name the
-- episode (the API bounds them like the other episode kinds). language (at
-- most 16 characters) and model (at most 64) may be empty. size is the byte
-- length of the decompressed WebVTT (the API caps it at 5 MiB, the client
-- cap) and sha256 its lower-case hex SHA-256. created_at is UTC milliseconds
-- (the API clamps it to the server clock plus two minutes, like a history
-- listened_at). The checks are defence in depth: the API validates first.
CREATE TABLE sync_generated_transcripts (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    id         text COLLATE "C" NOT NULL CHECK (id ~ '^[0-9a-f]{64}$'),
    feed_url   text NOT NULL,
    guid       text NOT NULL,
    language   text NOT NULL CHECK (char_length(language) <= 16),
    model      text NOT NULL CHECK (char_length(model) <= 64),
    size       bigint NOT NULL CHECK (size >= 0),
    sha256     text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    created_at bigint NOT NULL,
    removed    boolean NOT NULL,
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL,
    PRIMARY KEY (user_id, id)
);
CREATE INDEX sync_generated_transcripts_seq_idx ON sync_generated_transcripts (user_id, seq);

-- transcript_blobs holds the bytes: the gzip-compressed WebVTT (body), apart
-- from the metadata so the storage can move to object storage later without an
-- API change (S10: the Go BlobStore interface hides the table). One blob per
-- (user, id, sha256): an upload happens before the metadata that decides which
-- version is live (last writer wins), so uploads never replace each other and a
-- losing edit cannot destroy the winning bytes; versions the live metadata does
-- not name are cleaned after a sync, or purged. size_raw is the decompressed length,
-- size_gz the compressed one (what the per-user quota counts) and sha256 the
-- hash of the decompressed bytes, which the API verified. created_at is the
-- upload time, so blobs that never got live metadata can be purged after a
-- grace period. The body is stored as given (already compressed), so the column
-- opts out of Postgres' own compression.
CREATE TABLE transcript_blobs (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    id         text COLLATE "C" NOT NULL CHECK (id ~ '^[0-9a-f]{64}$'),
    body       bytea NOT NULL,
    size_raw   bigint NOT NULL CHECK (size_raw >= 0),
    size_gz    bigint NOT NULL CHECK (size_gz >= 0),
    sha256     text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    created_at timestamptz NOT NULL,
    PRIMARY KEY (user_id, id, sha256)
);
ALTER TABLE transcript_blobs ALTER COLUMN body SET STORAGE EXTERNAL;
