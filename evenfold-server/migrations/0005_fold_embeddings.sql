-- Each Fold's "meaning" numbers (embedding of its neutral headline + "In short"), from Workers AI,
-- to spot two Folds about the same story (see merge.ts). JSON list of 384 numbers.
ALTER TABLE folds ADD COLUMN embedding TEXT;
