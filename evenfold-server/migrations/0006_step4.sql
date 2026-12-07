-- Step 4: Explain Simply, How Europe sees it and Guess the Side clues, all written by Claude on the server.

-- Each story's language ("en", "de", "fr"…), from RSSFeeds.json. Folds and Today use only English
-- stories; "How Europe sees it" also reads the native-language ones.
ALTER TABLE stories ADD COLUMN language TEXT NOT NULL DEFAULT 'en';
-- The headline's embedding from Workers AI's multilingual model (bge-m3), which can match the same
-- story across languages. Only made for stories "How Europe sees it" compares.
ALTER TABLE stories ADD COLUMN embedding_m3 TEXT;

-- "Explain Simply": the Fold's In short, facts and sides rewritten for a 15-year-old (JSON).
ALTER TABLE folds ADD COLUMN simple_json TEXT;

-- "How Europe sees it" for international Folds.
CREATE TABLE europe_views (
  fold_id    TEXT PRIMARY KEY,
  view_json  TEXT,               -- the EuropeView Claude wrote (JSON), or NULL if it couldn't be written
  countries  TEXT NOT NULL,      -- JSON list of the countries it covers (to notice new ones joining)
  checked_at INTEGER NOT NULL,   -- when other countries' coverage was last looked for
  updated_at INTEGER NOT NULL    -- when the view was last written
);

-- "Guess the Side" clues: why a left-side or right-side outlet's headline is worded the way it is.
CREATE TABLE clues (
  link       TEXT PRIMARY KEY,   -- the article's link
  country    TEXT NOT NULL,
  outlet     TEXT NOT NULL,
  lean       TEXT NOT NULL,
  headline   TEXT NOT NULL,
  clue       TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

-- Claude requests and tokens per kind of work per day (fold, simple, europe, clues), for /v1/health.
CREATE TABLE claude_usage_by_kind (
  day           TEXT NOT NULL,
  kind          TEXT NOT NULL,
  requests      INTEGER NOT NULL DEFAULT 0,
  input_tokens  INTEGER NOT NULL DEFAULT 0,
  output_tokens INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (day, kind)
);
