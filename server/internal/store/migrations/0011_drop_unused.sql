-- Drops what nothing reads or writes any more, after the expand/contract
-- window of migrations 0008 and 0009:
--
-- * sync_episode_states.archived: 0009 stopped using it and kept it only so a
--   previous server binary (which selects it) kept working during a deploy or
--   after a rollback. No such binary runs now.
-- * sync_history_listened_idx: no query filters or orders sync_history by
--   listened_at (history is read by seq), so the index only costs writes.
--
-- IF EXISTS keeps the migration safe to run on a database that already lacks
-- either.

ALTER TABLE sync_episode_states DROP COLUMN IF EXISTS archived;
DROP INDEX IF EXISTS sync_history_listened_idx;
