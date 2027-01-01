/**
 * Server side of the Fundamentos lesson quiz (board idea #6, plan §3):
 * generation from the lesson's PDF blocks, storage as draft, attempts and
 * progress. The pure rules (validation, scoring, answer-key balancing)
 * live in quiz.ts; this file only supplies the database and the AI call.
 *
 * Generation philosophy mirrors the translation salvage (PRs #185–#188):
 * the primary model answers with a structured object; the reply is only
 * stored after validateQuiz passes; a rejected reply is retried once with
 * the issues fed back, then the alternate model family gets one attempt.
 * Nothing is ever served that did not validate.
 *
 * Cost guard: generation happens at most once per lesson+locale (the
 * result is stored), behind the global daily quota — the same bounded
 * lazy-generation pattern the public lesson endpoint uses for
 * translations. Hand-written seeds (quiz-seed.ts) skip the AI entirely.
 */
import { generateText, Output } from "ai";
import { z } from "zod";
import type { Sql } from "@/lib/db";
import type { Locale } from "@/lib/bible/books";
import {
  QUIZ_CYCLE_BADGE_BY_CYCLE,
  quizBadgeGrid,
  quizBadgesEarned,
  type BadgeId,
  type QuizBadgeGridEntry,
  type QuizCycleSpec,
} from "@/lib/badges";
import { consumeQuota } from "@/lib/rate-limit";
import { fundConfig } from "./config";
import { readLessonBlocks } from "./blocks-store.server";
import { fetchPdfBlocks } from "./pdf.server";
import type { LessonBlock } from "./lesson-blocks";
import {
  balanceAnswerKey,
  scoreAttempt,
  toPublicQuestion,
  validateQuiz,
  QUIZ_QUESTIONS_PER_LESSON,
  type QuizQuestion,
  type QuizScore,
} from "./quiz";
import { quizSeedFor } from "./quiz-seed";

const DAY_MS = 24 * 60 * 60 * 1000;

export type StoredQuiz = {
  questions: QuizQuestion[];
  status: "draft" | "published";
  model: string | null;
};

function isUndefinedTable(error: unknown): boolean {
  const e = error as { code?: string; message?: string } | null;
  return e?.code === "42P01" || /relation .* does not exist/i.test(String(e?.message ?? ""));
}

// ---------------------------------------------------------------------------
// Storage
// ---------------------------------------------------------------------------

export async function readStoredQuiz(sql: Sql, lessonKey: string, locale: Locale): Promise<StoredQuiz | null> {
  try {
    const rows = await sql<{ questions: QuizQuestion[]; status: string; model: string | null }>`
      select questions, status, model from fund_quiz_questions
      where lesson_key = ${lessonKey} and locale = ${locale}`;
    const row = rows[0];
    if (!row || !Array.isArray(row.questions)) return null;
    return { questions: row.questions, status: row.status === "published" ? "published" : "draft", model: row.model };
  } catch (error) {
    if (isUndefinedTable(error)) return null;
    throw error;
  }
}

export async function storeQuiz(
  sql: Sql,
  lessonKey: string,
  locale: Locale,
  questions: QuizQuestion[],
  model: string,
): Promise<void> {
  await sql`
    insert into fund_quiz_questions (lesson_key, locale, questions, status, model, updated_at)
    values (${lessonKey}, ${locale}, ${JSON.stringify(questions)}::jsonb, 'draft', ${model}, now())
    on conflict (lesson_key, locale) do update set
      questions = excluded.questions, model = excluded.model, updated_at = now()`;
}

/** True when the lesson belongs to a pilot cycle (draft quizzes are served for these). */
export async function isPilotLesson(sql: Sql, lessonKey: string): Promise<boolean> {
  const rows = await sql<{ cycle_number: number | null }>`
    select cycle_number from fund_lessons where lesson_key = ${lessonKey}`;
  const cycle = rows[0]?.cycle_number;
  return cycle !== null && cycle !== undefined && fundConfig.quizPilotCycles.includes(Number(cycle));
}

// ---------------------------------------------------------------------------
// Generation
// ---------------------------------------------------------------------------

const generatedQuizSchema = z.object({
  questions: z
    .array(
      z.object({
        prompt: z.string().trim().min(1),
        options: z.array(z.string().trim().min(1)).length(4),
        correctIndex: z.number().int().min(0).max(3),
        justification: z.string().trim().min(1),
        blockIndex: z.number().int().min(0),
        ref: z.string().trim().max(40).nullable(),
        difficulty: z.enum(["easy", "medium", "hard"]),
      }),
    )
    .length(QUIZ_QUESTIONS_PER_LESSON),
});

export function quizGenerationSystemPrompt(): string {
  return [
    "Você cria quizzes de múltipla escolha a partir das lições do Fundamentos (ensino bíblico em português brasileiro).",
    "Crie exatamente 12 perguntas sobre o que a LIÇÃO ensina, com 4 alternativas cada e exatamente 1 correta.",
    "Regras inegociáveis:",
    "- NUNCA copie o texto da Bíblia: nada de citação literal da Escritura nas perguntas ou alternativas. Teste o ensino da lição com paráfrases; quando fizer sentido, indique só a referência curta (ex.: Mt 28:18-20) no campo ref.",
    "- Toda resposta correta precisa estar ancorada num bloco da lição: blockIndex é o índice (0-based) do bloco que sustenta a resposta, e justification é uma frase curta ligando a resposta ao conteúdo desse bloco.",
    "- Blocos do tipo quote e table são contexto: nunca transforme o texto deles em pergunta nem copie trechos deles.",
    "- Alternativas plausíveis e de comprimentos parecidos: a correta pode ter no máximo ~1,5× o comprimento da distratora mais longa. Encurte a correta (só o essencial) e alongue as distratoras com detalhes plausíveis do mesmo nível. Em pelo menos metade das perguntas, uma distratora deve ser a alternativa mais longa.",
    "- Misture dificuldades: cerca de 4 fáceis, 6 médias e 2 difíceis. Varie a posição da alternativa correta.",
    "- Escreva em português brasileiro, no tom da lição.",
  ].join("\n");
}

export function quizGenerationPrompt(
  lessonTitle: string,
  blocks: LessonBlock[],
  feedback?: string[],
): string {
  const lines = blocks.map((b, i) => {
    const text = (b.text ?? "").replace(/\s+/g, " ").trim().slice(0, 500);
    return `[${i}] (${b.kind}) ${text}`;
  });
  return [
    `Lição: ${lessonTitle}`,
    "",
    "Blocos da lição (índice, tipo, texto):",
    ...lines,
    ...(feedback?.length
      ? ["", "A tentativa anterior foi rejeitada pela validação. Corrija estes problemas:", ...feedback.map((f) => `- ${f}`)]
      : []),
    "",
    "Responda com o objeto JSON do quiz (12 perguntas).",
  ].join("\n");
}

function parseGeneratedQuiz(raw: unknown): QuizQuestion[] | null {
  const parsed = generatedQuizSchema.safeParse(raw);
  if (!parsed.success) return null;
  return parsed.data.questions.map((q) => ({
    prompt: q.prompt,
    options: q.options,
    correctIndex: q.correctIndex,
    justification: q.justification,
    blockIndex: q.blockIndex,
    ref: q.ref?.trim() ? q.ref.trim() : null,
    difficulty: q.difficulty ?? "medium",
  }));
}

async function generateWithModel(
  model: string,
  lessonTitle: string,
  blocks: LessonBlock[],
  feedback?: string[],
): Promise<QuizQuestion[] | null> {
  const result = await generateText({
    model,
    system: quizGenerationSystemPrompt(),
    prompt: quizGenerationPrompt(lessonTitle, blocks, feedback),
    output: Output.object({ schema: generatedQuizSchema }),
    temperature: 0,
    maxRetries: 1,
    abortSignal: AbortSignal.timeout(90_000),
    providerOptions: { google: { thinkingConfig: { thinkingBudget: 0 } } },
  });
  return parseGeneratedQuiz(result.output);
}

/**
 * Generate + validate + store the quiz for a lesson (pt only in the
 * pilot; other locales arrive via the translation phase). Returns the
 * stored quiz, or null when generation could not produce a valid quiz
 * (budget exhausted, AI unavailable, validation failed on every path) —
 * the caller then answers "unavailable" and a later request retries.
 */
export async function generateLessonQuiz(
  sql: Sql,
  lessonKey: string,
  locale: Locale,
): Promise<StoredQuiz | null> {
  if (locale !== "pt") return null;

  const lessonRows = await sql<{ title: string; pdf_url: string | null }>`
    select title, pdf_url from fund_lessons where lesson_key = ${lessonKey}`;
  const lesson = lessonRows[0];
  if (!lesson) return null;

  // Canonical Portuguese blocks (stored, or extracted from the PDF now) —
  // the same source the reader serves.
  let blocks: LessonBlock[] = [];
  if (lesson.pdf_url) {
    blocks = (await readLessonBlocks(sql, lessonKey, lesson.pdf_url).catch(() => null)) ?? [];
    if (!blocks.length) {
      try {
        blocks = (await fetchPdfBlocks(lesson.pdf_url)).blocks;
      } catch (error) {
        console.error("[fundamentos] quiz PDF extraction failed", lessonKey, error);
      }
    }
  }
  if (!blocks.length) return null;
  const blockShapes = blocks.map((b) => ({ kind: b.kind, text: b.text ?? "" }));

  // Hand-written seed (L1): validated like model output, zero AI cost.
  const seed = quizSeedFor(lessonKey);
  if (seed) {
    const issues = validateQuiz(seed, blockShapes);
    if (issues.length) {
      console.error("[fundamentos] quiz seed failed validation", lessonKey, issues);
      return null;
    }
    await storeQuiz(sql, lessonKey, locale, seed, "seed");
    return { questions: seed, status: "draft", model: "seed" };
  }

  const budget = await consumeQuota("fund:quiz-gen:global", fundConfig.quizDailyLimit, DAY_MS);
  if (!budget.allowed) {
    console.warn("[fundamentos] quiz generation daily budget exhausted");
    return null;
  }

  let lastIssues: string[] = [];
  const attempt = async (model: string, feedback?: string[]): Promise<QuizQuestion[] | null> => {
    let questions: QuizQuestion[] | null = null;
    try {
      questions = await generateWithModel(model, lesson.title, blocks, feedback);
    } catch (error) {
      console.error("[fundamentos] quiz generation threw", lessonKey, model, error);
      return null;
    }
    if (!questions) return null;
    const issues = validateQuiz(questions, blockShapes);
    if (issues.length) {
      lastIssues = issues.map((i) => `${i.rule}@${i.question ?? "-"}: ${i.detail}`);
      console.warn(
        "[fundamentos] quiz rejected by validation",
        lessonKey,
        model,
        lastIssues,
      );
      return null;
    }
    return questions;
  };

  const primary = fundConfig.quizModel;
  let questions = await attempt(primary);
  if (!questions) {
    // Retry with the REAL validation issues as feedback (the salvage ladder:
    // primary again with corrections, then the alternate model family).
    questions = await attempt(primary, [
      "respeite exatamente 12 perguntas, 4 alternativas e 1 correta por pergunta",
      "ancore cada resposta num blockIndex existente e nunca copie texto de blocos quote",
      ...lastIssues.slice(0, 8),
    ]);
  }
  let modelUsed = primary;
  if (!questions) {
    modelUsed = fundConfig.translateAltModel;
    questions = await attempt(modelUsed, lastIssues.slice(0, 8));
  }
  if (!questions) return null;

  const balanced = balanceAnswerKey(questions, `${lessonKey}:${locale}`);
  await storeQuiz(sql, lessonKey, locale, balanced, modelUsed);
  return { questions: balanced, status: "draft", model: modelUsed };
}

/** Concurrent first requests for the same lesson share one generation run (per instance). */
const generationInFlight = new Map<string, Promise<StoredQuiz | null>>();

/**
 * The stored quiz for a lesson, generating it first when missing.
 * Returns the quiz plus whether it may be served: published quizzes are
 * served for any lesson; drafts only for pilot-cycle lessons (the pilot's
 * review surface is the TestFlight build itself).
 */
export async function ensureLessonQuiz(
  sql: Sql,
  lessonKey: string,
  locale: Locale,
): Promise<{ quiz: StoredQuiz; pilot: boolean } | null> {
  const pilot = await isPilotLesson(sql, lessonKey);
  let stored = await readStoredQuiz(sql, lessonKey, locale);
  if (!stored) {
    const key = `${lessonKey}:${locale}`;
    let run = generationInFlight.get(key);
    if (!run) {
      run = generateLessonQuiz(sql, lessonKey, locale).catch((error: unknown) => {
        console.error("[fundamentos] quiz generation failed", lessonKey, error);
        return null;
      });
      generationInFlight.set(key, run);
    }
    try {
      stored = await run;
    } finally {
      generationInFlight.delete(key);
    }
  }
  if (!stored) return null;
  if (stored.status !== "published" && !pilot) return null;
  return { quiz: stored, pilot: stored.status !== "published" };
}

// ---------------------------------------------------------------------------
// Attempts & progress
// ---------------------------------------------------------------------------

export type QuizAttemptResult = QuizScore & {
  /** Correct index + justification per question, revealed only after the attempt. */
  reveal: Array<{ correctIndex: number; justification: string }>;
  progress: QuizProgressRow;
};

export type QuizProgressRow = {
  lessonKey: string;
  locale: string;
  bestCorrect: number;
  bestPoints: number;
  attempts: number;
  completed: boolean;
  /** ISO timestamp of the first completion; null while not completed. */
  completedAt: string | null;
};

function toProgressRow(r: {
  lesson_key: string;
  locale: string;
  best_correct: number;
  best_points: number;
  attempts: number;
  completed: boolean;
  completed_at?: Date | string | null;
}): QuizProgressRow {
  return {
    lessonKey: r.lesson_key,
    locale: r.locale,
    bestCorrect: Number(r.best_correct),
    bestPoints: Number(r.best_points),
    attempts: Number(r.attempts),
    completed: r.completed,
    completedAt:
      r.completed_at instanceof Date
        ? r.completed_at.toISOString()
        : r.completed_at
          ? String(r.completed_at)
          : null,
  };
}

/**
 * Score and persist an attempt. The stored quiz is the answer key — the
 * client never receives correctIndex before submitting. Returns null when
 * the lesson has no servable quiz.
 */
export async function recordQuizAttempt(
  sql: Sql,
  userId: string,
  lessonKey: string,
  locale: Locale,
  answers: Array<number | null>,
): Promise<QuizAttemptResult | null> {
  const ensured = await ensureLessonQuiz(sql, lessonKey, locale);
  if (!ensured) return null;
  const { questions } = ensured.quiz;
  if (answers.length !== questions.length) return null;

  const prior = await sql<{ n: number }>`
    select count(*)::int as n from fund_quiz_attempts
    where user_id = ${userId} and lesson_key = ${lessonKey} and locale = ${locale}`;
  const priorAttempts = Number(prior[0]?.n ?? 0);
  const score = scoreAttempt(questions, answers, priorAttempts);

  await sql`
    insert into fund_quiz_attempts (user_id, lesson_key, locale, answers, correct_count, points, completed)
    values (${userId}, ${lessonKey}, ${locale}, ${JSON.stringify(answers)}::jsonb,
            ${score.correctCount}, ${score.points}, ${score.completed})`;
  const progressRows = await sql<{
    lesson_key: string;
    locale: string;
    best_correct: number;
    best_points: number;
    attempts: number;
    completed: boolean;
  }>`
    insert into fund_quiz_progress (user_id, lesson_key, locale, best_correct, best_points, attempts, completed, completed_at, updated_at)
    values (${userId}, ${lessonKey}, ${locale}, ${score.correctCount}, ${score.points}, 1, ${score.completed},
            case when ${score.completed} then now() else null end, now())
    on conflict (user_id, lesson_key, locale) do update set
      best_correct = greatest(fund_quiz_progress.best_correct, excluded.best_correct),
      best_points = greatest(fund_quiz_progress.best_points, excluded.best_points),
      attempts = fund_quiz_progress.attempts + 1,
      completed = fund_quiz_progress.completed or excluded.completed,
      completed_at = coalesce(fund_quiz_progress.completed_at, excluded.completed_at),
      updated_at = now()
    returning lesson_key, locale, best_correct, best_points, attempts, completed`;
  const progress = toProgressRow(progressRows[0]);
  return {
    ...score,
    reveal: questions.map((q) => ({ correctIndex: q.correctIndex, justification: q.justification })),
    progress,
  };
}

/** All quiz progress of a user + the points total (sum of per-lesson bests). */
export async function quizProgressForUser(
  sql: Sql,
  userId: string,
): Promise<{ lessons: QuizProgressRow[]; totalPoints: number }> {
  try {
    const rows = await sql<{
      lesson_key: string;
      locale: string;
      best_correct: number;
      best_points: number;
      attempts: number;
      completed: boolean;
      completed_at: Date | string | null;
    }>`
      select lesson_key, locale, best_correct, best_points, attempts, completed, completed_at
      from fund_quiz_progress where user_id = ${userId}
      order by lesson_key`;
    const lessons = rows.map(toProgressRow);
    return { lessons, totalPoints: lessons.reduce((sum, r) => sum + r.bestPoints, 0) };
  } catch (error) {
    if (isUndefinedTable(error)) return { lessons: [], totalPoints: 0 };
    throw error;
  }
}

export type QuizBadgeStats = {
  /** Lessons whose quiz the user completed (≥9/12), per fund_quiz_progress. */
  completedLessonKeys: string[];
  /** Every badge-awarding quiz cycle (badge id + all its lesson keys). */
  cycles: QuizCycleSpec[];
  totalPoints: number;
};

/**
 * Facts behind the quiz badges and points shown on profiles. Always read
 * from fund_quiz_progress (server-scored attempts) — badges are derived
 * from these facts, never stored from a client claim.
 */
export async function quizBadgeStatsForUser(sql: Sql, userId: string): Promise<QuizBadgeStats> {
  const progress = await quizProgressForUser(sql, userId);
  const cycles: QuizCycleSpec[] = [];
  try {
    const cycleNumbers = Object.keys(QUIZ_CYCLE_BADGE_BY_CYCLE)
      .map(Number)
      .sort((a, b) => a - b);
    for (const cycleNumber of cycleNumbers) {
      const rows = await sql<{ lesson_key: string }>`
        select lesson_key from fund_lessons where cycle_number = ${cycleNumber} order by lesson_key`;
      cycles.push({
        badgeId: QUIZ_CYCLE_BADGE_BY_CYCLE[cycleNumber],
        lessonKeys: rows.map((r) => r.lesson_key),
      });
    }
  } catch (error) {
    if (!isUndefinedTable(error)) throw error;
  }
  return {
    completedLessonKeys: progress.lessons.filter((l) => l.completed).map((l) => l.lessonKey),
    cycles,
    totalPoints: progress.totalPoints,
  };
}

/** Quiz badges earned by a user + their quiz points total (profile shelf). */
export async function quizBadgesForUser(
  sql: Sql,
  userId: string,
): Promise<{ badges: BadgeId[]; totalPoints: number }> {
  const stats = await quizBadgeStatsForUser(sql, userId);
  return {
    badges: quizBadgesEarned(stats.completedLessonKeys, stats.cycles),
    totalPoints: stats.totalPoints,
  };
}

/**
 * The profile badge GRID for a user: every quiz badge (earned + unearned)
 * with its earned date and best score, plus the points total. Derived from
 * the same server-scored progress facts as quizBadgesForUser — the grid is
 * presentation-complete, never a client claim.
 */
export async function quizBadgeGridForUser(
  sql: Sql,
  userId: string,
): Promise<{ grid: QuizBadgeGridEntry[]; totalPoints: number }> {
  const [progress, stats] = await Promise.all([
    quizProgressForUser(sql, userId),
    quizBadgeStatsForUser(sql, userId),
  ]);
  return {
    grid: quizBadgeGrid(
      progress.lessons.map((l) => ({
        lessonKey: l.lessonKey,
        completed: l.completed,
        completedAt: l.completedAt,
        bestCorrect: l.bestCorrect,
      })),
      stats.cycles,
    ),
    totalPoints: progress.totalPoints,
  };
}

/** Public (pre-attempt) view of a servable quiz. */
export function quizPublicPayload(ensured: { quiz: StoredQuiz; pilot: boolean }, lessonKey: string, locale: Locale) {
  return {
    ok: true as const,
    lessonKey,
    locale,
    status: ensured.pilot ? ("pilot" as const) : ("published" as const),
    questions: ensured.quiz.questions.map(toPublicQuestion),
  };
}
