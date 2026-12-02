-- Auto transcription (D35, S7, S13). Additive only: two nullable columns,
-- nothing existing is touched, so a previous server binary (whose INSERTs and
-- SELECTs name the old columns only) keeps working against this schema, and a
-- rollback needs no down migration.
--
-- sync_podcast_settings.auto_transcribe: NULL means the podcast follows the
-- general setting; else 'always' or 'never'.
--
-- sync_generated_transcripts.platform: the platform of the device that made
-- the transcript, NULL when unknown; else macos, ios, android, windows or
-- linux. The API checks the values first; the checks are defence in depth.

ALTER TABLE sync_podcast_settings
    ADD COLUMN auto_transcribe text CHECK (auto_transcribe IN ('always', 'never'));

ALTER TABLE sync_generated_transcripts
    ADD COLUMN platform text CHECK (platform IN ('macos', 'ios', 'android', 'windows', 'linux'));
