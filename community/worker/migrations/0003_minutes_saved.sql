-- Adds time saved to the leaderboard: per local day, and an all-time running total per entry.
-- schema.sql already has both, so run this only on a database created before it:
--   npx wrangler d1 execute psyflow-api --remote --file migrations/0003_minutes_saved.sql
-- Existing rows start at 0 and fill in as apps report. Running it twice fails with
-- "duplicate column name" and changes nothing.

ALTER TABLE daily ADD COLUMN minutes_saved REAL NOT NULL DEFAULT 0;
ALTER TABLE installs ADD COLUMN total_minutes REAL NOT NULL DEFAULT 0;
