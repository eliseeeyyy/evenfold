-- Each story's "meaning" numbers (embedding) from Workers AI, worked out once and reused,
-- so the same headline isn't sent to the model every 15 minutes. JSON list of 384 numbers.
ALTER TABLE stories ADD COLUMN embedding TEXT;
