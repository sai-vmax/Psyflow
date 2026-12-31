-- Several Macs on one leaderboard entry, and combined per-day figures for the board.
--   owner_id      set on a Mac added to someone's entry: that entry's install_id
--   e_*           the entry's combined words, minutes, speed, streak and local date
--   entry_daily   each entry's days with its Macs added together, capped per day
--   link_codes    one-time codes (hashed) for adding a Mac
-- Fills the combined figures from what each install has now, so the board is unchanged.
--   npx wrangler d1 execute psyflow-api --remote --file migrations/0006_entries.sql

ALTER TABLE installs ADD COLUMN owner_id TEXT;
ALTER TABLE installs ADD COLUMN e_words INTEGER NOT NULL DEFAULT 0;
ALTER TABLE installs ADD COLUMN e_minutes REAL NOT NULL DEFAULT 0;
ALTER TABLE installs ADD COLUMN e_wpm INTEGER NOT NULL DEFAULT 0;
ALTER TABLE installs ADD COLUMN e_streak INTEGER NOT NULL DEFAULT 0;
ALTER TABLE installs ADD COLUMN e_today TEXT;

CREATE INDEX IF NOT EXISTS installs_owner ON installs (owner_id) WHERE owner_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS installs_e_words ON installs (e_words DESC) WHERE name IS NOT NULL;

CREATE TABLE IF NOT EXISTS entry_daily (
  entry_id      TEXT NOT NULL,
  day           TEXT NOT NULL,
  words         INTEGER NOT NULL DEFAULT 0,
  minutes_saved REAL    NOT NULL DEFAULT 0,
  PRIMARY KEY (entry_id, day)
);

CREATE INDEX IF NOT EXISTS entry_daily_day ON entry_daily (day);

CREATE TABLE IF NOT EXISTS link_codes (
  code_hash  TEXT PRIMARY KEY,
  entry_id   TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  used_at    INTEGER
);

CREATE INDEX IF NOT EXISTS link_codes_entry ON link_codes (entry_id, created_at);

INSERT OR REPLACE INTO entry_daily (entry_id, day, words, minutes_saved)
  SELECT install_id, day, MIN(words, 50000), MIN(minutes_saved, 960) FROM daily;

UPDATE installs SET
  e_words = (SELECT COALESCE(SUM(words), 0) FROM entry_daily WHERE entry_id = installs.install_id),
  e_minutes = (SELECT COALESCE(SUM(minutes_saved), 0) FROM entry_daily WHERE entry_id = installs.install_id),
  e_wpm = wpm,
  e_streak = streak,
  e_today = local_today;
