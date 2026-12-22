-- Share link takedown (S6 of odd/tasks/launch-fixes.md): the maintainer removes
-- a share from the backoffice by its code. The record is deleted and the code
-- is kept here, so the share host answers 410 Gone for it and the code is never
-- issued again (UpsertShare treats a tombstoned code as taken). Additive only:
-- one new table, nothing existing is touched, so the previous server binary
-- keeps working against this database and a rollback needs no down migration.
--
-- Only the code and the time are kept, nothing about the item or anyone.

CREATE TABLE IF NOT EXISTS share_takedowns (
    code           text PRIMARY KEY CHECK (code ~ '^[a-z0-9]{8,10}$'),
    taken_down_at  timestamptz NOT NULL
);
