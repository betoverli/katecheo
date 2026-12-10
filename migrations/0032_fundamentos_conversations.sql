-- KA-26 Fundamentos conversations: follow-up context (réplica/tréplica) + per-user history.
-- Additive only (the preview and production deployments share one database).
create table if not exists fund_conversations (
  id          text primary key,
  user_id     text not null,
  title       text not null,
  locale      text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists fund_conversations_user_idx on fund_conversations (user_id, updated_at desc);

-- One row per turn side. `payload` keeps what the app rendered for an assistant turn
-- (covered, lessons, suggestions, bibleRefs) so a reopened conversation looks the same.
create table if not exists fund_messages (
  id               bigserial primary key,
  conversation_id  text not null references fund_conversations (id) on delete cascade,
  role             text not null check (role in ('user', 'assistant')),
  content          text not null,
  standalone       text,
  payload          jsonb,
  created_at       timestamptz not null default now()
);
create index if not exists fund_messages_conversation_idx on fund_messages (conversation_id, id);
