-- Psyflow leaderboard and usage stats. Apply with:
--   npx wrangler d1 execute psyflow-api --remote --file schema.sql
--
-- No IP addresses, headers or user agents are stored. The leaderboard and usage stats use
-- separate random IDs and separate tables, and nothing here links one to the other.

-- Leaderboard ---------------------------------------------------------------

CREATE TABLE IF NOT EXISTS installs (
  install_id     TEXT PRIMARY KEY,            -- random UUID v4, leaderboard only
  name           TEXT,                        -- public display name; NULL = hidden by the owner
  name_key       TEXT UNIQUE,                 -- lowercase, dashes removed
  banned         INTEGER NOT NULL DEFAULT 0,  -- 1 = can't take a name or report
  total_words    INTEGER NOT NULL DEFAULT 0,  -- all time, the sum of this install's daily rows
  total_minutes  REAL    NOT NULL DEFAULT 0,  -- time saved, all time (migrations/0003_minutes_saved.sql)
  wpm            INTEGER NOT NULL DEFAULT 0,  -- latest speaking speed, 0 = not known yet
  streak         INTEGER NOT NULL DEFAULT 0,  -- latest day streak
  local_today    TEXT,                        -- the app's local date at the last report
  chip_family    TEXT,                        -- "M3" etc., only if the person shows it
  chip_tier      TEXT,                        -- "", "Pro", "Max", "Ultra"; NULL when hidden
  badge          TEXT,                        -- "creator" or NULL; set only by the owner (migrations/0002_badge.sql)
  reports        INTEGER NOT NULL DEFAULT 0,
  last_report_at INTEGER,                     -- unix seconds, for the one-report-per-hour limit
  backfill_at    INTEGER,                     -- start of the current hour of backfill batches
  backfill_n     INTEGER NOT NULL DEFAULT 0,  -- backfill batches in that hour
  history_import INTEGER NOT NULL DEFAULT 0,  -- 1 = keep days before the join window (owner-granted)
  history_complete INTEGER NOT NULL DEFAULT 0, -- 1 = full history received since the grant
  created_day    TEXT NOT NULL,
  -- Another Mac on someone's entry (migrations/0006_entries.sql): the entry's install_id. Such
  -- rows have no name; the entry's row holds the name, badge and history grant.
  owner_id       TEXT,
  -- The entry's combined figures, on the entry's row: all of its Macs together.
  e_words        INTEGER NOT NULL DEFAULT 0,
  e_minutes      REAL    NOT NULL DEFAULT 0,
  e_wpm          INTEGER NOT NULL DEFAULT 0,
  e_streak       INTEGER NOT NULL DEFAULT 0,
  e_today        TEXT
);

CREATE INDEX IF NOT EXISTS installs_total_words ON installs (total_words DESC) WHERE name IS NOT NULL;
CREATE INDEX IF NOT EXISTS installs_wpm ON installs (wpm DESC) WHERE name IS NOT NULL;
CREATE INDEX IF NOT EXISTS installs_owner ON installs (owner_id) WHERE owner_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS installs_e_words ON installs (e_words DESC) WHERE name IS NOT NULL;

-- Words and minutes saved per local day, kept for good. A report replaces the days it carries,
-- so re-sending a day, however old, never counts it twice. Days before the join window
-- (30 days before joining) are dropped unless the owner granted a history import.
CREATE TABLE IF NOT EXISTS daily (
  install_id TEXT NOT NULL,
  day        TEXT NOT NULL,
  words      INTEGER NOT NULL DEFAULT 0,
  minutes_saved REAL  NOT NULL DEFAULT 0,
  PRIMARY KEY (install_id, day)
);

CREATE INDEX IF NOT EXISTS daily_day ON daily (day);

-- An entry's days with all of its Macs added together, capped at the per-day limits, so more
-- Macs never count for more than one person could dictate. The board ranks from these.
CREATE TABLE IF NOT EXISTS entry_daily (
  entry_id      TEXT NOT NULL,
  day           TEXT NOT NULL,
  words         INTEGER NOT NULL DEFAULT 0,
  minutes_saved REAL    NOT NULL DEFAULT 0,
  PRIMARY KEY (entry_id, day)
);

CREATE INDEX IF NOT EXISTS entry_daily_day ON entry_daily (day);

-- One-time codes for adding a Mac to an entry. Only a SHA-256 of the code is stored; used and
-- expired codes are deleted after an hour.
CREATE TABLE IF NOT EXISTS link_codes (
  code_hash  TEXT PRIMARY KEY,
  entry_id   TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  used_at    INTEGER
);

CREATE INDEX IF NOT EXISTS link_codes_entry ON link_codes (entry_id, created_at);

-- Usage stats (owner only; only platform-wide totals are public) ----------

-- One row per usage ID per local day, holding the validated payload. Pruned after 400 days.
CREATE TABLE IF NOT EXISTS usage_daily (
  usage_id      TEXT NOT NULL,
  day           TEXT NOT NULL,
  payload       TEXT NOT NULL,                -- JSON, checked against usage-schema.mjs
  words         INTEGER NOT NULL DEFAULT 0,
  dictations    INTEGER NOT NULL DEFAULT 0,
  minutes_saved REAL    NOT NULL DEFAULT 0,
  tokens        INTEGER NOT NULL DEFAULT 0,
  cloud_usd     REAL    NOT NULL DEFAULT 0,
  PRIMARY KEY (usage_id, day)
);

CREATE INDEX IF NOT EXISTS usage_daily_day ON usage_daily (day);

-- Kept for good: running totals per usage ID.
CREATE TABLE IF NOT EXISTS usage_installs (
  usage_id        TEXT PRIMARY KEY,           -- random UUID v4, usage stats only
  first_day       TEXT NOT NULL,
  last_day        TEXT NOT NULL,
  last_active_day TEXT,
  words           INTEGER NOT NULL DEFAULT 0,
  dictations      INTEGER NOT NULL DEFAULT 0,
  minutes_saved   REAL    NOT NULL DEFAULT 0,
  tokens          INTEGER NOT NULL DEFAULT 0,
  cloud_usd       REAL    NOT NULL DEFAULT 0,
  wpm             INTEGER NOT NULL DEFAULT 0, -- latest, 0 = not known
  last_report_at  INTEGER
);

CREATE INDEX IF NOT EXISTS usage_installs_first_day ON usage_installs (first_day);
CREATE INDEX IF NOT EXISTS usage_installs_last_active ON usage_installs (last_active_day);

-- Kept for good: platform totals per day, for trends past the 400-day window.
CREATE TABLE IF NOT EXISTS usage_day_totals (
  day           TEXT PRIMARY KEY,
  active        INTEGER NOT NULL DEFAULT 0,   -- usage IDs with a dictation that day
  words         INTEGER NOT NULL DEFAULT 0,
  dictations    INTEGER NOT NULL DEFAULT 0,
  minutes_saved REAL    NOT NULL DEFAULT 0,
  tokens        INTEGER NOT NULL DEFAULT 0,
  cloud_usd     REAL    NOT NULL DEFAULT 0
);

-- Kept for good: months that earned a month of subscription cost avoided, per usage ID.
CREATE TABLE IF NOT EXISTS usage_paid_months (
  usage_id TEXT NOT NULL,
  month    TEXT NOT NULL,                     -- YYYY-MM
  PRIMARY KEY (usage_id, month)
);

-- Small key/value store. Holds the last OpenSSF Scorecard score for the README badge.
CREATE TABLE IF NOT EXISTS meta (
  key        TEXT PRIMARY KEY,
  value      TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
