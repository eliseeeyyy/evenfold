-- Faster news: feeds are checked every 2 minutes, Folds are made every 5.

-- What each feed last told us, so unchanged feeds can be skipped (conditional requests), and a
-- pause for feeds that asked us to slow down (HTTP 429 or 403).
CREATE TABLE feed_state (
  url           TEXT PRIMARY KEY,
  etag          TEXT,              -- the feed's ETag, sent back as If-None-Match
  last_modified TEXT,              -- the feed's Last-Modified, sent back as If-Modified-Since
  paused_until  INTEGER            -- after a 429 or 403: not asked again before this time (ms since 1970)
);

-- A job that mustn't run twice at once (making Folds): who holds it, and until when at the latest.
CREATE TABLE job_locks (
  name  TEXT PRIMARY KEY,
  until INTEGER NOT NULL
);

-- How many feeds had something new in each run (the rest were unchanged or paused).
ALTER TABLE runs ADD COLUMN feeds_changed INTEGER;
ALTER TABLE runs ADD COLUMN feeds_paused INTEGER;
