-- Folders (D24): a named group of podcasts of the Library, one synced item per
-- (user, folder id), merged whole by (updated_at, device_id) like every kind
-- (S19); a deleted folder stays as a tombstone (removed). id is the client-made
-- UUID (the API accepts the lowercase canonical form only). name is 1 to 40
-- characters, colour one of the smart list tokens, icon one of a fixed set of
-- tokens, position the place in the manual order (equal positions are allowed;
-- clients break ties). The checks are defence in depth: the API validates
-- first. Additive: nothing existing is touched, so a previous server binary
-- keeps working against this database. One table per migration, so no
-- transaction locks two sync tables and a rolling upgrade cannot deadlock with
-- a sync. Rows are never deleted except with the user (ON DELETE CASCADE).

CREATE TABLE sync_folders (
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    id         uuid NOT NULL,
    name       text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 40),
    colour     text NOT NULL CHECK (colour IN ('mist', 'sky', 'sage', 'sand', 'rose', 'violet')),
    icon       text NOT NULL CHECK (icon IN ('folder', 'star', 'heart', 'news', 'tech', 'sports', 'music', 'kids', 'learn', 'comedy')),
    position   bigint NOT NULL CHECK (position >= 0),
    removed    boolean NOT NULL,
    updated_at bigint NOT NULL,
    device_id  text COLLATE "C" NOT NULL,
    seq        bigint NOT NULL,
    PRIMARY KEY (user_id, id)
);
CREATE INDEX sync_folders_seq_idx ON sync_folders (user_id, seq);
