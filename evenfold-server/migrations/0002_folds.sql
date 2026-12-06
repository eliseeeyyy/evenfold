-- Step 2: Folds written by Claude Haiku, the Daily Fold, and a daily count of Claude requests.

-- One row per story group the server has folded (or tried to fold).
CREATE TABLE folds (
  id              TEXT PRIMARY KEY,   -- stays the same when the Fold is remade with more outlets
  country         TEXT NOT NULL,      -- two-letter country code, e.g. "gb"
  status          TEXT NOT NULL,      -- "ok" (shown in the app) or "failed" (failed the checks twice, never shown)
  fail_reason     TEXT,               -- why it failed, for the logs
  fold_json       TEXT,               -- the Fold Claude wrote (JSON), when status is "ok"
  story_ids       TEXT NOT NULL,      -- JSON list of the stories in the group (to recognise it next time)
  outlets         TEXT NOT NULL,      -- JSON list of the outlets in the group (to spot new outlets)
  sources         TEXT NOT NULL,      -- JSON list of each outlet's article: outlet, lean, headline, link, date
  outlet_count    INTEGER NOT NULL,
  latest_story_at INTEGER NOT NULL,   -- the newest article in the group (milliseconds since 1970)
  model           TEXT NOT NULL,      -- e.g. "claude-haiku-5-5"
  input_tokens    INTEGER NOT NULL DEFAULT 0,
  output_tokens   INTEGER NOT NULL DEFAULT 0,
  created_at      INTEGER NOT NULL,   -- when this group was first folded
  updated_at      INTEGER NOT NULL    -- when the Fold was last (re)made
);

-- Makes "this country's Folds, newest first" quick.
CREATE INDEX folds_by_country ON folds (country, status, latest_story_at DESC);
-- Makes deleting old Folds quick.
CREATE INDEX folds_by_update ON folds (updated_at);

-- Each country's Daily Fold, picked at 06:00 UK time.
CREATE TABLE daily_folds (
  country   TEXT NOT NULL,
  day       TEXT NOT NULL,             -- the UK date, e.g. "2026-12-06"
  fold_id   TEXT NOT NULL,
  picked_at INTEGER NOT NULL,
  PRIMARY KEY (country, day)
);

-- What Claude was asked each day (UK date), for the 400-a-day cap and /v1/health.
CREATE TABLE claude_usage (
  day           TEXT PRIMARY KEY,
  requests      INTEGER NOT NULL DEFAULT 0,  -- every request sent to Claude, retries included
  input_tokens  INTEGER NOT NULL DEFAULT 0,
  output_tokens INTEGER NOT NULL DEFAULT 0,
  folds_made    INTEGER NOT NULL DEFAULT 0,
  folds_failed  INTEGER NOT NULL DEFAULT 0
);
