-- Fundamentos native reading + translation (pt → en/es).
-- Segment-level translation cache: one row per (Portuguese source segment, target locale),
-- keyed by the SHA-256 of the source text. The source text itself is not stored — it is
-- recomputed from fund_lessons/fund_chunks on every request and matched by hash, so a
-- re-ingested lesson automatically misses the cache only for the segments that changed.
-- Additive only, safe to re-run (the preview and production share one database).
create table if not exists fund_translations (
  source_hash     text not null,               -- sha256 hex of the Portuguese segment
  locale          text not null check (locale in ('en', 'es')),
  translated_text text not null,
  model           text,                        -- model that produced it (audit / re-translate)
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  primary key (source_hash, locale)
);
create index if not exists fund_translations_locale_idx on fund_translations (locale);
