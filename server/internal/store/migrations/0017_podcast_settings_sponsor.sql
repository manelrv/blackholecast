-- Sponsor chapter skip (D23, layer 1).
-- Additive only: one nullable column, nothing existing is touched, so a
-- previous server binary (whose INSERTs and SELECTs name the old columns only)
-- keeps working against this schema, and a rollback needs no down migration.
--
-- sync_podcast_settings.skip_sponsor_chapters: NULL means off (the default);
-- else a boolean. One table in this migration, like 0013.

ALTER TABLE sync_podcast_settings
    ADD COLUMN skip_sponsor_chapters boolean;
