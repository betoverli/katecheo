-- KA-26 Fundamentos: questions the assistant could not answer (refusals / not covered), so the
-- content gaps are visible to the admin. Additive only. No user id: only a keyed hash.
create table if not exists fund_unanswered (
  id                 bigserial primary key,
  question           text not null,
  standalone         text,
  queries            text[] not null default '{}',
  reason             text,
  top_similarity     real,
  suggested_lessons  text[] not null default '{}',
  user_hash          text,
  locale             text,
  source             text not null default 'app',
  created_at         timestamptz not null default now()
);
create index if not exists fund_unanswered_created_idx on fund_unanswered (created_at desc);
