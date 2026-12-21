-- Episode length of a share (T10 of odd/tasks/share-links.md): the share page
-- draws the minute of a "?t=" link on it. Additive and nullable: records that
-- already exist keep working (NULL means the app did not know the length), the
-- previous server binary ignores the column, and a rollback needs no down
-- migration. Public metadata of the item, like the rest of the record. The
-- range is the one the API validates (1 second to two days), as a second line
-- of defence. The table is small (one row per shared item), so adding the CHECK
-- constraint costs nothing.

ALTER TABLE shares ADD COLUMN IF NOT EXISTS duration_seconds integer
    CHECK (duration_seconds BETWEEN 1 AND 172800);
