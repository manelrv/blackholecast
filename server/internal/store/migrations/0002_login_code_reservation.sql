-- A code is usable only when active. New codes are inserted inactive and
-- activated after the mail provider accepted them; rows that existed before
-- this migration were already usable.
ALTER TABLE login_codes ADD COLUMN active boolean NOT NULL DEFAULT true;

-- Retention purge (by creation time) must not scan the table.
CREATE INDEX login_codes_created_idx ON login_codes (created_at);
