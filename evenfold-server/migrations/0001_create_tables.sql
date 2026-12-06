-- Evenfold's database tables. Wrangler runs this once to create them ("a migration").

-- One row per news story.
CREATE TABLE stories (
  id           TEXT PRIMARY KEY,   -- a short fingerprint of the story's link, so the same story is saved once
  country      TEXT NOT NULL,      -- two-letter country code, e.g. "gb", or "europe" for Europe-wide outlets
  outlet       TEXT NOT NULL,      -- e.g. "BBC News"
  lean         TEXT NOT NULL,      -- left / centreLeft / centre / centreRight / right / unknown (from RSSFeeds.json)
  kind         TEXT NOT NULL,      -- home / mixed / searchOnly (from RSSFeeds.json)
  title        TEXT NOT NULL,
  description  TEXT,
  link         TEXT NOT NULL,
  image_url    TEXT,
  category     TEXT,               -- "Sport" for sport stories, otherwise empty
  is_world     INTEGER NOT NULL DEFAULT 0, -- 1 if the outlet filed it under world news
  title_key    TEXT NOT NULL,      -- the headline in lowercase letters and numbers only, to spot repeats
  published_at INTEGER NOT NULL,   -- when the outlet published it (milliseconds since 1970)
  collected_at INTEGER NOT NULL    -- when the server first saved it
);

-- Makes "this country's newest stories" quick.
CREATE INDEX stories_by_country ON stories (country, published_at DESC);
-- The same headline is only saved once per country.
CREATE UNIQUE INDEX stories_unique_title ON stories (country, title_key);
-- Makes deleting old stories quick.
CREATE INDEX stories_by_date ON stories (published_at);

-- One row per collection run, for /v1/health.
CREATE TABLE runs (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  started_at    INTEGER NOT NULL,
  finished_at   INTEGER NOT NULL,
  feeds_total   INTEGER NOT NULL,
  feeds_failed  INTEGER NOT NULL,
  stories_found INTEGER NOT NULL,
  stories_new   INTEGER NOT NULL,
  failed_feeds  TEXT NOT NULL      -- JSON list of the feeds that failed and why
);
