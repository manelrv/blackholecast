-- Cover tint of a share (T10 of odd/tasks/share-links.md): the colour bucket
-- (0 to 11, a hue in steps of 30 degrees) of the record's cover, computed by the
-- share host when it first processes the cover, so the page can glow in the
-- cover's colour without fetching or decoding anything while it renders. NULL
-- means not computed yet (the page uses the default bucket). Public metadata of
-- the item. Additive and nullable: existing records keep working, the previous
-- server binary ignores the column and a rollback needs no down migration.
-- The table is small (one row per shared item), so adding the CHECK constraint
-- costs nothing.

ALTER TABLE shares ADD COLUMN IF NOT EXISTS tint smallint
    CHECK (tint BETWEEN 0 AND 11);
