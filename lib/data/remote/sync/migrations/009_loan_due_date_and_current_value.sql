-- Migration 009: loan due dates and current market values (#157).
--
-- The client pushes these columns, but no earlier migration created
-- them, so the server rejected every loan and media-item push with
-- `column "..." does not exist`. The rejected entries stay pending on
-- the device and are pushed by the first sync after this migration.
--
-- `current_value` is DOUBLE PRECISION because SQLite's REAL is an 8-byte
-- float; PostgreSQL's REAL has only 4 bytes and would alter prices.
--
-- Safe to run more than once.

ALTER TABLE loans ADD COLUMN IF NOT EXISTS due_at BIGINT;
ALTER TABLE media_items ADD COLUMN IF NOT EXISTS current_value DOUBLE PRECISION;
ALTER TABLE media_items ADD COLUMN IF NOT EXISTS current_value_as_of BIGINT;
