-- The token rotated in a session's last rotation, and when: a replay of exactly
-- that token shortly afterwards is a retry (lost response, parallel refresh),
-- not theft.
ALTER TABLE sessions ADD COLUMN prev_refresh_hash bytea;
ALTER TABLE sessions ADD COLUMN rotated_at timestamptz;
