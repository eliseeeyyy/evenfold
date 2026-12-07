-- A different Claude cap for one UK day (e.g. extra requests for testing). Days without a row use
-- the normal cap (`dailyRequestCap` in claude.ts), so an override ends by itself at midnight UK time.
CREATE TABLE daily_cap_overrides (
  day TEXT PRIMARY KEY,   -- the UK date, e.g. "2026-12-07"
  cap INTEGER NOT NULL
);
