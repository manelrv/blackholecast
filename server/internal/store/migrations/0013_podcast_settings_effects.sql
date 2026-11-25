-- Listening effects (D22, silence trimming and voice boost), part 1 of 2.
-- Additive only: two nullable columns, nothing existing is touched, so a
-- previous server binary (whose INSERTs and SELECTs name the old columns only)
-- keeps working against this schema, and a rollback needs no down migration.
--
-- sync_podcast_settings.trim_level and voice_boost: NULL means the podcast
-- follows the global setting; else trim_level is one of off, light, medium,
-- strong, and voice_boost a boolean. The check is defence in depth (the API
-- validates first).
--
-- One table per migration (each commits on its own), so no transaction holds
-- locks on both sync tables: a sync running during a rolling upgrade writes
-- podcast settings before listening stats, and this order matches it.

ALTER TABLE sync_podcast_settings
    ADD COLUMN trim_level text CHECK (trim_level IN ('off', 'light', 'medium', 'strong')),
    ADD COLUMN voice_boost boolean;
