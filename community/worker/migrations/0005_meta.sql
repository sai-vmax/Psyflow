-- Small key/value store. Holds the last OpenSSF Scorecard score for the README badge.
--   npx wrangler d1 execute psyflow-api --remote --file migrations/0005_meta.sql

CREATE TABLE IF NOT EXISTS meta (
  key        TEXT PRIMARY KEY,
  value      TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
