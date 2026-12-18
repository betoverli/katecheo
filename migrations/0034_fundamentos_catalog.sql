-- KA-27 Fundamentos browse: lesson metadata from the public listAll API (description, cover,
-- hosted teacher photo, Spotify episode, publish date, position inside the cycle).
-- Additive only: nullable columns, safe to re-run (the preview and production share one database).
alter table fund_lessons add column if not exists description text;
alter table fund_lessons add column if not exists thumb_url text;
alter table fund_lessons add column if not exists author_avatar_url text;
alter table fund_lessons add column if not exists spotify_url text;
alter table fund_lessons add column if not exists published_at timestamptz;
alter table fund_lessons add column if not exists cycle_order integer;
