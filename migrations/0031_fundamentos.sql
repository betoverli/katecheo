-- KA-25 Fundamentos: knowledge base for the "Fundamentos" AI tab.
-- Additive only. One row per lesson; PDF / edited video / live(s) are sources of that lesson;
-- chunks reference both their source and their lesson.
-- pgvector is enabled when the server offers it (Neon). The embedded PGLite fallback (local
-- preview / tests) has no vector extension, so the embedding column is added conditionally and
-- retrieval falls back to Portuguese full-text search there.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'vector') then
    create extension if not exists vector;
  end if;
end
$$;

create table if not exists fund_lessons (
  lesson_key   text primary key,              -- 'L147' or 'special-<slug>'
  number       integer unique,
  title        text not null,
  slug         text,
  cycle_number integer,
  cycle_title  text,
  author       text,
  pdf_url      text,
  page_url     text,
  api_id       text,
  updated_at   timestamptz not null default now()
);

create table if not exists fund_sources (
  id           text primary key,              -- 'pdf:L147' or 'yt:<videoId>'
  lesson_key   text not null references fund_lessons (lesson_key) on delete cascade,
  kind         text not null check (kind in ('pdf', 'edited', 'live')),
  url          text not null,
  video_id     text,
  title        text,
  duration_s   integer,
  content_hash text,
  status       text not null default 'pending'
               check (status in ('pending', 'ready', 'failed', 'no_captions')),
  chunk_count  integer not null default 0,
  error        text,
  ingested_at  timestamptz,
  created_at   timestamptz not null default now()
);
create index if not exists fund_sources_lesson_idx on fund_sources (lesson_key);
create index if not exists fund_sources_status_idx on fund_sources (status);

create table if not exists fund_chunks (
  id         bigserial primary key,
  source_id  text not null references fund_sources (id) on delete cascade,
  lesson_key text not null references fund_lessons (lesson_key) on delete cascade,
  ord        integer not null,
  body       text not null,
  page       integer,                         -- PDF page (1-based)
  t_start    integer,                         -- video seconds
  t_end      integer,
  tsv        tsvector generated always as (to_tsvector('portuguese', body)) stored,
  unique (source_id, ord)
);
create index if not exists fund_chunks_lesson_idx on fund_chunks (lesson_key);
create index if not exists fund_chunks_tsv_idx on fund_chunks using gin (tsv);

do $$
begin
  if exists (select 1 from pg_extension where extname = 'vector') then
    execute 'alter table fund_chunks add column if not exists embedding vector(768)';
    execute 'create index if not exists fund_chunks_embedding_idx on fund_chunks using hnsw (embedding vector_cosine_ops)';
  end if;
end
$$;

-- YouTube WebSub subscription state (lease renewal) and received notifications.
create table if not exists fund_websub (
  topic              text primary key,
  callback           text not null,
  lease_seconds      integer,
  expires_at         timestamptz,
  last_requested_at  timestamptz,
  last_verified_at   timestamptz,
  last_notified_at   timestamptz
);

create table if not exists fund_events (
  id          bigserial primary key,
  video_id    text,
  title       text,
  received_at timestamptz not null default now(),
  status      text not null default 'received',   -- received | ingested | skipped | pending | failed
  detail      text
);
create index if not exists fund_events_video_idx on fund_events (video_id);

-- Minimal Q&A log for quality review (no answer text beyond what the user saw).
create table if not exists fund_qa_log (
  id            bigserial primary key,
  user_id       text not null,
  locale        text,
  question      text not null,
  covered       boolean not null,
  lesson_keys   text[] not null default '{}',
  top_score     real,
  latency_ms    integer,
  input_tokens  integer,
  output_tokens integer,
  created_at    timestamptz not null default now()
);
create index if not exists fund_qa_log_user_idx on fund_qa_log (user_id, created_at);
