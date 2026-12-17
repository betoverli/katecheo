-- PENDING (KA-27): kept out of migrations/ on purpose. migrations/*.sql runs on every Vercel
-- build (scripts/migrate.mjs) and preview builds share the production DATABASE_URL, so this
-- file only moves to migrations/0034_fundamentos_catalog.sql after Beto approves applying it.
-- The app and the sync tolerate the missing columns until then (fields come back null).
-- KA-27 Fundamentos browse: lesson metadata from the public listAll API (description, cover,
-- hosted teacher photo, Spotify episode, publish date, position inside the cycle).
-- Additive only: nullable columns, safe to re-run (the preview and production share one database).
alter table fund_lessons add column if not exists description text;
alter table fund_lessons add column if not exists thumb_url text;
alter table fund_lessons add column if not exists author_avatar_url text;
alter table fund_lessons add column if not exists spotify_url text;
alter table fund_lessons add column if not exists published_at timestamptz;
alter table fund_lessons add column if not exists cycle_order integer;
