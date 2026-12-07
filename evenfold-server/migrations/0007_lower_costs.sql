-- Lower costs before launch: prompt caching, Guess the Side clues through the Batches API.

-- Tokens of cached instructions, counted apart because they're priced apart
-- (written: 1.25× the input price; read: 0.1×).
ALTER TABLE claude_usage ADD COLUMN cache_write_tokens INTEGER NOT NULL DEFAULT 0;
ALTER TABLE claude_usage ADD COLUMN cache_read_tokens INTEGER NOT NULL DEFAULT 0;
ALTER TABLE claude_usage_by_kind ADD COLUMN cache_write_tokens INTEGER NOT NULL DEFAULT 0;
ALTER TABLE claude_usage_by_kind ADD COLUMN cache_read_tokens INTEGER NOT NULL DEFAULT 0;

-- Clues: how many times one was asked for, and why the last one was rejected (it's asked once more).
ALTER TABLE clues ADD COLUMN attempts INTEGER NOT NULL DEFAULT 1;
ALTER TABLE clues ADD COLUMN note TEXT;

-- Clue batches sent to the Batches API and not collected yet.
CREATE TABLE clue_batches (
  id         TEXT PRIMARY KEY,   -- Anthropic's batch ID
  jobs       TEXT NOT NULL,      -- JSON: each request's headlines, to check the answers against
  created_at INTEGER NOT NULL
);
