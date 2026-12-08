-- "How Europe sees it" views are prepared as soon as an international Fold is made, then checked for
-- new countries only once more, 6 hours later. `rechecked` is 1 once that check has been done.
ALTER TABLE europe_views ADD COLUMN rechecked INTEGER NOT NULL DEFAULT 0;
