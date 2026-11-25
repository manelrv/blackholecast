-- Listening effects (D22), part 2 of 2. Additive only: a column with a default,
-- so a previous server binary keeps working against this schema.
--
-- sync_listening_stats.trim_saved_ms: milliseconds saved by silence trimming,
-- a counter like skip_saved_ms (0 to 2^53-1, the API bound; bigint holds it,
-- the check keeps it non-negative). Rows from before, and uploads from apps
-- that do not know the field, are 0. The same row, the same last-write-wins.

ALTER TABLE sync_listening_stats
    ADD COLUMN trim_saved_ms bigint NOT NULL DEFAULT 0 CHECK (trim_saved_ms >= 0);
