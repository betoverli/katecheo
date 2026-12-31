-- Fundamentos lesson quiz (board idea #6, pilot: Ciclo 1, pt).
-- Questions are generated from the lesson's PDF blocks, validated against
-- them (answer anchored to a real block; no verbatim Bible text — the app
-- never displays Scripture, only short references), and stored as DRAFT:
-- a human reviews before anything becomes 'published'. In the pilot the
-- native quiz endpoints serve draft rows for pilot-cycle lessons only,
-- flagged as pilot content (the TestFlight build is the review surface).
-- Attempts are scored on the server; progress keeps the best result per
-- user+lesson and feeds points/badges in later phases.
-- Additive only, safe to re-run (preview and production share one database).
create table if not exists fund_quiz_questions (
  lesson_key  text not null,
  locale      text not null,
  questions   jsonb not null,             -- QuizQuestion[] (quiz.ts): prompt, options, correctIndex, justification, blockIndex, ref, difficulty
  status      text not null default 'draft' check (status in ('draft', 'published')),
  model       text,                       -- generation model (or 'seed' for hand-written)
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (lesson_key, locale)
);

create table if not exists fund_quiz_attempts (
  id            bigserial primary key,
  user_id       text not null,
  lesson_key    text not null,
  locale        text not null,
  answers       jsonb not null,           -- chosen option index per question (null = unanswered)
  correct_count integer not null,
  points        integer not null,
  completed     boolean not null default false,
  created_at    timestamptz not null default now()
);
create index if not exists fund_quiz_attempts_user_idx on fund_quiz_attempts (user_id, lesson_key, created_at desc);

-- Best result per user+lesson (maintained on every attempt insert).
create table if not exists fund_quiz_progress (
  user_id       text not null,
  lesson_key    text not null,
  locale        text not null,
  best_correct  integer not null default 0,
  best_points   integer not null default 0,
  attempts      integer not null default 0,
  completed     boolean not null default false,
  completed_at  timestamptz,
  updated_at    timestamptz not null default now(),
  primary key (user_id, lesson_key, locale)
);
