-- Smart lists (S3): saved episode filters, one synced item per (user, list id),
-- merged whole by (updated_at, device_id) like every kind (S19); a deleted
-- list stays as a tombstone (removed). id is the client-made UUID (the API
-- accepts the lowercase canonical form only). definition is the filter as a
-- JSON object, validated and made canonical by the API (known keys, bounded
-- sizes, at most 64 KiB); jsonb does not keep key order or spacing, so the API
-- writes it back in its own canonical form. The checks are defence in depth:
-- name is 1 to 80 characters, colour one of the token names, definition an
-- object. Additive: nothing existing is touched, so a previous server binary
-- keeps working against this database. Rows are never deleted except with the
-- user (ON DELETE CASCADE).

CREATE TABLE sync_smart_lists (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    id         uuid NOT NULL,
    name       text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
    colour     text NOT NULL CHECK (colour IN ('mist', 'sky', 'sage', 'sand', 'rose', 'violet')),
    definition jsonb NOT NULL CHECK (jsonb_typeof(definition) = 'object'),
    removed    boolean NOT NULL,
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL,
    PRIMARY KEY (user_id, id)
);
CREATE INDEX sync_smart_lists_seq_idx ON sync_smart_lists (user_id, seq);
