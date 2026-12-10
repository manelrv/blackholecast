-- Episode sort order per podcast (S6). Additive only: one nullable column,
-- nothing existing is touched (no UPDATE, no DELETE, no rewrite of rows), so
-- the previous server binary (whose INSERTs and SELECTs name the old columns
-- only) keeps working against this schema, and a rollback needs no down
-- migration.
--
-- sync_podcast_settings.episode_sort: NULL means the podcast follows the
-- default order (the synced default_episode_sort setting, or the podcast's
-- own rule); else 'newest', 'oldest', 'longest' or 'shortest'. The API checks
-- the values first; the check is defence in depth.

ALTER TABLE sync_podcast_settings
    ADD COLUMN episode_sort text CHECK (episode_sort IN ('newest', 'oldest', 'longest', 'shortest'));
