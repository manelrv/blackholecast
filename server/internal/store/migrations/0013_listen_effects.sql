-- Listening effects (D22, silence trimming and voice boost). Additive only:
-- three columns with a default or nullable, nothing existing is touched, so a
-- previous server binary (whose INSERTs and SELECTs name the old columns only)
-- keeps working against this schema, and a rollback needs no down migration.
--
-- sync_listening_stats.trim_saved_ms: milliseconds saved by silence trimming,
-- a counter like skip_saved_ms (0 to 2^53-1, the API bound; bigint holds it,
-- the check keeps it non-negative). Rows from before, and uploads from apps
-- that do not know the field, are 0. The same row, the same last-write-wins.
--
-- sync_podcast_settings.trim_level and voice_boost: NULL means the podcast
-- follows the global setting; else trim_level is one of off, light, medium,
-- strong, and voice_boost a boolean. The check is defence in depth (the API
-- validates first).

ALTER TABLE sync_listening_stats
    ADD COLUMN trim_saved_ms bigint NOT NULL DEFAULT 0 CHECK (trim_saved_ms >= 0);

ALTER TABLE sync_podcast_settings
    ADD COLUMN trim_level text CHECK (trim_level IN ('off', 'light', 'medium', 'strong')),
    ADD COLUMN voice_boost boolean;
