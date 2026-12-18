-- Adds the optional badge on leaderboard entries ("creator", set only by the owner through
-- POST /v1/admin/moderate). schema.sql already has it, so run this only on a database
-- created before it:
--   npx wrangler d1 execute psyflow-api --remote --file migrations/0002_badge.sql
-- Running it twice fails with "duplicate column name: badge" and changes nothing.

ALTER TABLE installs ADD COLUMN badge TEXT;
