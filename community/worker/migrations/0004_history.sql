-- Full-history sending after joining, and the owner-granted history import.
--   backfill_at / backfill_n   backfill batches skip the hourly limit, up to a number per hour
--   history_import             1 = keep days before the join window (set by the owner)
--   history_complete           1 = the app has sent its full history since import was granted
-- Daily rows are no longer pruned: they are the per-day ledger that keeps a re-sent day from
-- counting twice. schema.sql already has these columns, so run this only on a database
-- created before it:
--   npx wrangler d1 execute psyflow-api --remote --file migrations/0004_history.sql

ALTER TABLE installs ADD COLUMN backfill_at INTEGER;
ALTER TABLE installs ADD COLUMN backfill_n INTEGER NOT NULL DEFAULT 0;
ALTER TABLE installs ADD COLUMN history_import INTEGER NOT NULL DEFAULT 0;
ALTER TABLE installs ADD COLUMN history_complete INTEGER NOT NULL DEFAULT 0;
