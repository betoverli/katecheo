-- Fundamentos native reading from the source PDF (build 663 feedback:
-- heuristic formatting was "inutilizável"; the PDF is the source of truth).
-- One row per lesson: reader blocks extracted from the apostila PDF's own
-- typography (headings, quotes, lists, tables, emphasis spans, markers),
-- cached so a lesson open never re-downloads/re-parses the PDF. Regenerated
-- when the PDF URL changes or the extractor version bumps.
-- Additive only, safe to re-run (preview and production share one database).
create table if not exists fund_lesson_blocks (
  lesson_key        text primary key,
  pdf_url           text not null,
  pdf_hash          text not null,               -- sha256 of the PDF bytes extracted
  extractor_version integer not null,            -- PDF_BLOCKS_VERSION in pdf-blocks.ts
  blocks            jsonb not null,              -- LessonBlock[] (Portuguese, canonical)
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
