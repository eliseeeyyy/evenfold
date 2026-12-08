-- News sitemaps: the same article can now arrive from an outlet's sitemap and its RSS feed, sometimes
-- with slightly different headlines. `link_key` is the article's link written the same way every time
-- (lowercase, without "https://", "www.", "?…", "#…" or a slash at the end), to recognise it.
ALTER TABLE stories ADD COLUMN link_key TEXT;
UPDATE stories SET link_key = replace(replace(lower(link), 'https://', ''), 'http://', '');
UPDATE stories SET link_key = substr(link_key, 5) WHERE link_key LIKE 'www.%';
UPDATE stories SET link_key = substr(link_key, 1, instr(link_key, '?') - 1) WHERE instr(link_key, '?') > 0;
UPDATE stories SET link_key = substr(link_key, 1, instr(link_key, '#') - 1) WHERE instr(link_key, '#') > 0;
UPDATE stories SET link_key = rtrim(link_key, '/');
CREATE INDEX stories_by_link ON stories (country, link_key);

-- Each source's links from last time (short fingerprints), so only new articles are processed and
-- saved; the rest were saved before. This keeps each run's work (and Cloudflare CPU time) small.
ALTER TABLE feed_state ADD COLUMN last_links TEXT;

-- Today's answer for each country with Folds (the UK and Ireland), made once after each collection or
-- Fold run that changed something, so each app request just reads it instead of building it again.
CREATE TABLE today_answers (
  country TEXT PRIMARY KEY,
  json    TEXT NOT NULL,      -- the /v1/today answer
  made_at INTEGER NOT NULL    -- when it was made (milliseconds since 1970)
);
