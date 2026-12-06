-- Retrying failed stories once after 2 hours, and remaking Folds made with older rules.
-- When the last attempt for this group failed (milliseconds since 1970), or NULL if it worked.
ALTER TABLE folds ADD COLUMN failed_at INTEGER;
-- 1 once a failed group has had its one extra try after 2 hours.
ALTER TABLE folds ADD COLUMN retried INTEGER NOT NULL DEFAULT 0;
-- Which version of the instructions made the Fold (see `promptVersion` in fold.ts). Older ones are remade once.
ALTER TABLE folds ADD COLUMN prompt_version INTEGER NOT NULL DEFAULT 1;
-- Groups that already failed count from when they failed.
UPDATE folds SET failed_at = updated_at WHERE status = 'failed';
