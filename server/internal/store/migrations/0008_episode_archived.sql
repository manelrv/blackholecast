-- Archived episodes (S24, D20): an episode the user hid without marking it
-- played. It is a field of the episode state item and merges with it (whole
-- item, last writer wins), so it needs no table of its own. Additive: rows
-- stored before this migration read as not archived.

ALTER TABLE sync_episode_states ADD COLUMN archived boolean NOT NULL DEFAULT false;
