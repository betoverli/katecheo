/** Native v1: Fundamentos AI Q&A (bearer auth + per-user daily quota) and conversation history. */
import { z } from "zod";
import { getSql, type Sql } from "@/lib/db";
import type { Locale } from "@/lib/bible/books";
import { consumeQuota, peekQuota } from "@/lib/rate-limit";
import { askFundamentos } from "@/lib/fundamentos/ask.server";
import { encodeAskStreamEvent, type FundAskStreamEvent, type FundAskStreamSink } from "@/lib/fundamentos/ask-stream";
import { fundConfig } from "@/lib/fundamentos/config";
import { conversationTitle } from "@/lib/fundamentos/conversation";
import { logUnanswered } from "@/lib/fundamentos/unanswered.server";
import { buildFundCatalog, catalogVersion, type FundCatalog } from "@/lib/fundamentos/browse";
import { catalogRows, isUndefinedColumn } from "@/lib/fundamentos/store.server";
import { paragraphsFromChunks, type LessonParagraph } from "@/lib/fundamentos/lesson-content";
import type { LessonBlock } from "@/lib/fundamentos/lesson-blocks";
import { readLessonBlocks, writeLessonBlocks } from "@/lib/fundamentos/blocks-store.server";
import { fetchPdfBlocks } from "@/lib/fundamentos/pdf.server";
import {
  applyBlockTranslations,
  BLOCK_TRANSLATE_CACHE_PREFIX,
  blockTranslationSegments,
} from "@/lib/fundamentos/translate-blocks";
import { sourceHash, type TranslationStatus } from "@/lib/fundamentos/translate";
import { translateTexts } from "@/lib/fundamentos/translate.server";
import {
  appendTurn,
  createConversation,
  deleteConversation,
  findConversation,
  listConversations,
  loadTurns,
} from "@/lib/fundamentos/conversations.server";
import { QUIZ_QUESTIONS_PER_LESSON } from "@/lib/fundamentos/quiz";
import {
  ensureLessonQuiz,
  quizProgressForUser,
  quizPublicPayload,
  recordQuizAttempt,
} from "@/lib/fundamentos/quiz.server";

const DAY_MS = 24 * 60 * 60 * 1000;

export const fundConversationIdSchema = z.string().trim().min(8).max(64).regex(/^[A-Za-z0-9-]+$/);

export const fundamentosAskSchema = z.object({
  question: z.string().trim().min(3).max(fundConfig.maxQuestionChars),
  locale: z.string().max(32).optional(),
  /** null/absent = new conversation (created on the first answered question). */
  conversationId: fundConversationIdSchema.nullable().optional(),
  /**
   * Opt-in NDJSON streaming (see fundamentos/ask-stream.ts): the answer text is
   * delivered provisionally as it is generated and the classic JSON body arrives
   * in a closing `final` event. Absent/false = the classic single-JSON response,
   * so older app builds keep working unchanged.
   */
  stream: z.boolean().optional(),
});

export function normalizeFundLocale(raw: string | undefined | null): Locale {
  const v = (raw ?? "").toLowerCase();
  if (v.startsWith("en")) return "en";
  if (v.startsWith("es")) return "es";
  return "pt";
}

const quotaKey = (userId: string) => `fund:ask:${userId}`;

export async function fundamentosStatusForUser(userId: string) {
  const limit = fundConfig.dailyLimit;
  const q = await peekQuota(quotaKey(userId), limit, DAY_MS);
  return { ok: true as const, limit, remaining: q.remaining, resetAt: q.resetAt };
}

type ConversePrep = {
  existing: Awaited<ReturnType<typeof findConversation>>;
  quota: { remaining: number; resetAt: string | null };
  locale: Locale;
};

/**
 * Everything that must settle BEFORE an answer can start — and before a
 * stream can open, so conversation/quota failures stay plain HTTP errors
 * (404/429 JSON) in both response modes.
 */
async function prepareConverse(
  sql: Sql,
  userId: string,
  payload: z.infer<typeof fundamentosAskSchema>,
  opts: { quota?: boolean },
): Promise<{ error: { status: number; body: unknown } } | { prep: ConversePrep }> {
  const limit = fundConfig.dailyLimit;
  let existing: ConversePrep["existing"] = null;
  if (payload.conversationId) {
    existing = await findConversation(sql, userId, payload.conversationId);
    if (!existing) return { error: { status: 404, body: { ok: false, error: "conversation_not_found" } } };
  }
  let quota: ConversePrep["quota"] = { remaining: limit, resetAt: null };
  if (opts.quota !== false) {
    const q = await consumeQuota(quotaKey(userId), limit, DAY_MS);
    quota = { remaining: q.remaining, resetAt: q.resetAt };
    if (!q.allowed) {
      return { error: { status: 429, body: { ok: false, error: "daily_limit", limit, remaining: 0, resetAt: q.resetAt } } };
    }
  }
  return { prep: { existing, quota, locale: normalizeFundLocale(payload.locale) } };
}

/** Ask + persist + shape the response body. Shared by the classic and streamed paths. */
async function runConverse(
  sql: Sql,
  userId: string,
  payload: z.infer<typeof fundamentosAskSchema>,
  prep: ConversePrep,
  opts: { debug?: boolean; stream?: FundAskStreamSink } = {},
): Promise<{ status: number; body: unknown }> {
  const limit = fundConfig.dailyLimit;
  const { existing, quota, locale } = prep;
  const started = Date.now();
  try {
    const history = existing ? await loadTurns(sql, existing.id) : [];
    // Diagnostics are always computed (refusal log) but only returned to the admin route.
    const { debug, ...result } = await askFundamentos(sql, payload.question, locale, {
      history,
      debug: true,
      ...(opts.stream ? { stream: opts.stream } : {}),
    });
    if (!result.covered) {
      await logUnanswered(sql, {
        question: payload.question.trim(),
        result: { ...result, debug },
        userId,
        source: opts.debug ? "admin" : "app",
      }).catch((e: unknown) => console.error("[fundamentos] unanswered log", e));
    }
    const latency = Date.now() - started;
    const conversation = existing ?? (await createConversation(sql, userId, conversationTitle(payload.question), locale));
    await appendTurn(sql, conversation.id, payload.question.trim(), result);
    await sql`
      insert into fund_qa_log (user_id, locale, question, covered, lesson_keys, latency_ms, input_tokens, output_tokens)
      values (${userId}, ${locale}, ${payload.question.slice(0, 600)}, ${result.covered},
              ${result.lessons.map((l) => l.lessonKey)}, ${latency}, ${result.usage.inputTokens}, ${result.usage.outputTokens})`.catch(
      (e: unknown) => console.error("[fundamentos] qa log", e),
    );
    return {
      status: 200,
      body: {
        ...result,
        ...(opts.debug ? { debug } : {}),
        conversationId: conversation.id,
        title: conversation.title,
        turn: history.length + 1,
        limit,
        remaining: quota.remaining,
        resetAt: quota.resetAt,
      },
    };
  } catch (error) {
    console.error("[fundamentos] ask failed", error);
    return { status: 502, body: { ok: false, error: "ai_unavailable", limit, remaining: quota.remaining } };
  }
}

/**
 * Ask inside a conversation. The server keeps the turns: the app sends only `conversationId`
 * + the new question. Quota is per question. `opts.quota=false` + `debug` is used by the admin
 * route for preview verification only.
 */
export async function converseForUser(
  sql: Sql,
  userId: string,
  payload: z.infer<typeof fundamentosAskSchema>,
  opts: { quota?: boolean; debug?: boolean } = {},
): Promise<{ status: number; body: unknown }> {
  const prepared = await prepareConverse(sql, userId, payload, opts);
  if ("error" in prepared) return prepared.error;
  return runConverse(sql, userId, payload, prepared.prep, opts);
}

/**
 * Streamed ask (`stream: true`): same conversation/quota/persistence as
 * converseForUser, but the answer text is pushed as NDJSON delta events while
 * it is generated and the classic response body closes the stream in a
 * `final` event. Pre-stream failures (unknown conversation, quota) resolve
 * as the usual `{ status, body }` so the HTTP layer can answer plain JSON.
 */
export async function converseForUserStreamed(
  sql: Sql,
  userId: string,
  payload: z.infer<typeof fundamentosAskSchema>,
): Promise<{ status: number; body: unknown } | { stream: ReadableStream<Uint8Array> }> {
  const prepared = await prepareConverse(sql, userId, payload, {});
  if ("error" in prepared) return prepared.error;
  const { prep } = prepared;
  const encoder = new TextEncoder();
  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      const send = (event: FundAskStreamEvent) => {
        try {
          controller.enqueue(encoder.encode(encodeAskStreamEvent(event)));
        } catch {
          // Client disconnected; the ask still finishes and is persisted.
        }
      };
      void (async () => {
        try {
          const outcome = await runConverse(sql, userId, payload, prep, {
            stream: {
              onDelta: (text) => send({ type: "delta", text }),
              onReset: () => send({ type: "reset" }),
            },
          });
          send({ type: "final", status: outcome.status, body: outcome.body });
        } catch (error) {
          console.error("[fundamentos] ask stream failed", error);
          send({ type: "error", error: "ai_unavailable" });
        } finally {
          try {
            controller.close();
          } catch {
            // Already closed/cancelled.
          }
        }
      })();
    },
  });
  return { stream };
}

export async function askFundamentosForUser(
  userId: string,
  payload: z.infer<typeof fundamentosAskSchema>,
): Promise<{ status: number; body: unknown }> {
  return converseForUser(await getSql(), userId, payload);
}

export async function askFundamentosStreamForUser(
  userId: string,
  payload: z.infer<typeof fundamentosAskSchema>,
): Promise<{ status: number; body: unknown } | { stream: ReadableStream<Uint8Array> }> {
  return converseForUserStreamed(await getSql(), userId, payload);
}

export async function listFundConversationsForUser(userId: string) {
  const sql = await getSql();
  return { ok: true as const, conversations: await listConversations(sql, userId) };
}

export async function getFundConversationForUser(userId: string, id: string): Promise<{ status: number; body: unknown }> {
  if (!fundConversationIdSchema.safeParse(id).success) return { status: 404, body: { ok: false, error: "conversation_not_found" } };
  const sql = await getSql();
  const conversation = await findConversation(sql, userId, id);
  if (!conversation) return { status: 404, body: { ok: false, error: "conversation_not_found" } };
  const turns = await loadTurns(sql, id, 200);
  return {
    status: 200,
    body: {
      ok: true,
      conversation,
      turns: turns.map((t) => ({ question: t.question, createdAt: t.createdAt, response: t.response })),
    },
  };
}

export async function deleteFundConversationForUser(userId: string, id: string): Promise<{ status: number; body: unknown }> {
  if (!fundConversationIdSchema.safeParse(id).success) return { status: 404, body: { ok: false, error: "conversation_not_found" } };
  const sql = await getSql();
  const ok = await deleteConversation(sql, userId, id);
  return ok ? { status: 200, body: { ok: true } } : { status: 404, body: { ok: false, error: "conversation_not_found" } };
}

/** KA-27: public browse catalog (cycles → lessons). Same data for everyone, cached per instance. */
const CATALOG_TTL_MS = 5 * 60 * 1000;

export type FundCatalogResponse = FundCatalog & {
  locale: Locale;
  translationStatus: TranslationStatus;
  /**
   * Cycles whose draft quizzes the app may offer (the pilot list the quiz
   * endpoints themselves enforce, fundConfig.quizPilotCycles). Stamped on
   * every catalog response in fundamentosCatalog so the iOS quiz-card gate
   * is data-driven instead of a hard-coded cycle number; older app builds
   * ignore the field.
   */
  quizPilotCycles?: number[];
};

const catalogCache = new Map<Locale, { at: number; value: FundCatalogResponse }>();

/**
 * Translate the catalog's human text (cycle titles, lesson titles, descriptions)
 * in place on a deep copy. Author names stay as-is. The version fingerprint is
 * recomputed over the translated content so ETag/disk-cache invalidation works
 * per locale.
 */
async function localizeCatalog(sql: Sql, catalog: FundCatalog, locale: Locale): Promise<FundCatalogResponse> {
  if (locale === "pt") return { ...catalog, locale, translationStatus: "original" };
  const copy: FundCatalog = JSON.parse(JSON.stringify(catalog)) as FundCatalog;
  const slots: Array<{ get: () => string; set: (v: string) => void }> = [];
  for (const cycle of copy.cycles) {
    slots.push({ get: () => cycle.title, set: (v) => (cycle.title = v) });
  }
  for (const lesson of [...copy.cycles.flatMap((c) => c.lessons), ...copy.extras]) {
    slots.push({ get: () => lesson.title, set: (v) => (lesson.title = v) });
    if (lesson.description) {
      slots.push({ get: () => lesson.description ?? "", set: (v) => (lesson.description = v) });
    }
    if (lesson.cycleTitle) {
      slots.push({ get: () => lesson.cycleTitle ?? "", set: (v) => (lesson.cycleTitle = v) });
    }
  }
  // Never block the catalog on cold-cache translation: one small slice per
  // request, Portuguese fallback for the rest, cache warms progressively.
  const result = await translateTexts(sql, slots.map((slot) => slot.get()), locale, {
    maxGenerateSegments: 40,
    generateDeadlineMs: 8_000,
  });
  result.texts.forEach((text, i) => slots[i].set(text));
  return {
    ...copy,
    version: `${catalogVersion(copy.cycles, copy.extras)}-${locale}`,
    locale,
    translationStatus: result.status,
  };
}

export async function fundamentosCatalog(
  opts: { locale?: string | null; sql?: Sql; now?: number } = {},
): Promise<{ status: number; body: FundCatalogResponse | { ok: false; error: string } }> {
  const locale = normalizeFundLocale(opts.locale);
  const now = opts.now ?? Date.now();
  // Stamp the quiz pilot cycles on every response (never cached into the
  // stored value, so an env change takes effect without a cache flush).
  const stamp = (value: FundCatalogResponse): FundCatalogResponse => ({
    ...value,
    quizPilotCycles: fundConfig.quizPilotCycles,
  });
  const cached = catalogCache.get(locale);
  if (!opts.sql && cached && now - cached.at < CATALOG_TTL_MS) {
    return { status: 200, body: stamp(cached.value) };
  }
  try {
    const sql = opts.sql ?? (await getSql());
    const { lessons, sources } = await catalogRows(sql);
    const value = await localizeCatalog(sql, buildFundCatalog(lessons, sources), locale);
    // Never pin a partial/fallback catalog for the full TTL: the next request
    // should retry translation once the AI/budget recovers.
    if (!opts.sql && value.translationStatus !== "partial" && value.translationStatus !== "fallback") {
      catalogCache.set(locale, { at: now, value });
    }
    return { status: 200, body: stamp(value) };
  } catch (error) {
    console.error("[fundamentos] catalog failed", error);
    // Serve the last good catalog when the database hiccups; otherwise a clean 503.
    if (!opts.sql && cached) return { status: 200, body: stamp(cached.value) };
    return { status: 503, body: { ok: false, error: "catalog_unavailable" } };
  }
}

/** 'L147', 'L1.1', 'special-<slug>' (see catalog.ts lessonKeyFor). */
export const fundLessonKeySchema = z
  .string()
  .trim()
  .max(80)
  .regex(/^(L\d+(\.\d+)?|special-[A-Za-z0-9][A-Za-z0-9_-]*)$/);

export type FundLessonContent = {
  ok: true;
  lesson: {
    lessonKey: string;
    number: number | null;
    title: string;
    author: string | null;
    description: string | null;
    cycleNumber: number | null;
    cycleTitle: string | null;
    pdfUrl: string | null;
    pageUrl: string | null;
    thumbUrl: string | null;
  };
  locale: Locale;
  translationStatus: TranslationStatus;
  /** Fingerprint of the Portuguese source paragraphs; changes when the apostila is re-ingested. */
  version: string;
  /** False when the lesson has no ingested PDF text yet (client falls back to PDF/video). */
  hasText: boolean;
  paragraphs: LessonParagraph[];
  /**
   * Formatted reader blocks extracted from the source PDF's typography
   * (headings, quotes, lists, tables, emphasis spans, markers), with
   * Bible refs located for note-style pills. Empty when the lesson has
   * no reachable PDF. `paragraphs` stays for older app builds.
   */
  blocks: LessonBlock[];
  /** "pdf" = blocks carry the apostila's own formatting; "unavailable" = no PDF. */
  formatSource: "pdf" | "unavailable";
};

type LessonContentRow = {
  lesson_key: string;
  number: number | null;
  title: string;
  cycle_number: number | null;
  cycle_title: string | null;
  author: string | null;
  pdf_url: string | null;
  page_url: string | null;
  description: string | null;
  thumb_url: string | null;
};

async function lessonContentRow(sql: Sql, lessonKey: string): Promise<LessonContentRow | null> {
  try {
    const rows = await sql<LessonContentRow>`
      select lesson_key, number, title, cycle_number, cycle_title, author, pdf_url, page_url,
             description, thumb_url
      from fund_lessons where lesson_key = ${lessonKey}`;
    return rows[0] ?? null;
  } catch (error) {
    if (!isUndefinedColumn(error)) throw error;
    // Database without migration 0034 yet: original columns only.
    type Legacy = Omit<LessonContentRow, "description" | "thumb_url">;
    const rows = await sql<Legacy>`
      select lesson_key, number, title, cycle_number, cycle_title, author, pdf_url, page_url
      from fund_lessons where lesson_key = ${lessonKey}`;
    return rows[0] ? { ...rows[0], description: null, thumb_url: null } : null;
  }
}

/**
 * Native lesson reading, formatted from the source PDF.
 *
 * The Portuguese blocks come from the apostila PDF's own typography
 * (pdf-blocks.ts, cached in fund_lesson_blocks) and are canonical for
 * every locale: en/es translate block by block with inline-emphasis
 * markers preserved (translate-blocks.ts), then references are re-scanned
 * in the target language so pills stay tappable with localised book
 * names. Block translations use a versioned cache key, so the old
 * paragraph-pipeline cache — which lost/mangled formatting — is never
 * served again; the pre-warm script regenerates it within the daily
 * budget (each request still generates only a bounded slice).
 *
 * When a lesson has no PDF, or the PDF is unreachable, blocks come back
 * empty with formatSource "unavailable" and the plain chunk paragraphs
 * are served for older builds — no guessed formatting is presented as
 * the apostila's. Public, like the catalog: the PDFs are public content.
 */
export async function fundamentosLesson(
  lessonKeyRaw: string,
  localeRaw?: string | null,
  sql?: Sql,
): Promise<{ status: number; body: FundLessonContent | { ok: false; error: string } }> {
  const parsed = fundLessonKeySchema.safeParse(lessonKeyRaw);
  if (!parsed.success) return { status: 404, body: { ok: false, error: "lesson_not_found" } };
  const lessonKey = parsed.data;
  const locale = normalizeFundLocale(localeRaw);
  try {
    const db = sql ?? (await getSql());
    const lesson = await lessonContentRow(db, lessonKey);
    if (!lesson) return { status: 404, body: { ok: false, error: "lesson_not_found" } };

    // Canonical Portuguese blocks from the PDF (stored, or extracted now).
    let sourceBlocks: LessonBlock[] = [];
    let formatSource: FundLessonContent["formatSource"] = "unavailable";
    if (lesson.pdf_url) {
      sourceBlocks = (await readLessonBlocks(db, lessonKey, lesson.pdf_url).catch(() => null)) ?? [];
      if (!sourceBlocks.length) {
        try {
          const extracted = await fetchPdfBlocks(lesson.pdf_url);
          sourceBlocks = extracted.blocks;
          // Incomplete = a content image could not be hosted yet
          // (Blob unconfigured/upload failure). Serve the blocks, but
          // do not persist them or the missing pictures are cached away.
          if (sourceBlocks.length && extracted.complete) {
            await writeLessonBlocks(db, lessonKey, lesson.pdf_url, extracted.pdfHash, sourceBlocks).catch((error: unknown) =>
              console.error("[fundamentos] lesson blocks store failed", error),
            );
          }
        } catch (error) {
          console.error("[fundamentos] lesson PDF extraction failed", lessonKey, error);
        }
      }
      if (sourceBlocks.length) formatSource = "pdf";
    }

    // Plain paragraphs stay for older app builds (and as the honest
    // fallback when no PDF formatting is available).
    let paragraphs: LessonParagraph[] = [];
    if (!sourceBlocks.length) {
      const chunks = await db<{ ord: number; body: string; page: number | null }>`
        select c.ord, c.body, c.page
        from fund_chunks c join fund_sources s on s.id = c.source_id
        where c.lesson_key = ${lessonKey} and s.kind = 'pdf'
        order by c.ord`;
      paragraphs = paragraphsFromChunks(chunks);
    }
    const version = sourceHash(
      sourceBlocks.length
        ? sourceBlocks.map((b) => `${b.kind}:${b.text}:${b.image?.url ?? ""}`).join("\n")
        : paragraphs.map((p) => p.text).join("\n"),
    ).slice(0, 16);

    // Header (title/description/cycle) keeps the existing translation
    // cache; blocks translate separately under the versioned cache key.
    const header = [lesson.title, lesson.description ?? "", lesson.cycle_title ?? ""];
    const headerResult = await translateTexts(db, header, locale);
    const [title, description, cycleTitle] = headerResult.texts;

    let blocks: LessonBlock[] = sourceBlocks;
    let translationStatus: TranslationStatus = headerResult.status;
    if (locale !== "pt" && sourceBlocks.length) {
      // One segment per block, one per table cell: the Portuguese PDF
      // structure (grid included) is identical in every locale.
      const { segments, refs } = blockTranslationSegments(sourceBlocks);
      const result = await translateTexts(db, segments, locale, {
        cacheKeyPrefix: BLOCK_TRANSLATE_CACHE_PREFIX,
      });
      translationStatus = result.status;
      blocks = applyBlockTranslations(sourceBlocks, segments, refs, result.texts, locale);
    } else if (locale !== "pt" && paragraphs.length) {
      const result = await translateTexts(db, paragraphs.map((p) => p.text), locale);
      translationStatus = result.status;
      paragraphs = paragraphs.map((p, i) => ({ ...p, text: result.texts[i] ?? p.text }));
    }
    if (sourceBlocks.length) {
      paragraphs = blocks.map((b) => ({
        text: b.marker ? `${b.marker} ${b.text}` : b.text,
        page: null,
        heading: b.kind === "heading" || b.kind === "subheading",
      }));
    }

    return {
      status: 200,
      body: {
        ok: true,
        lesson: {
          lessonKey: lesson.lesson_key,
          number: lesson.number === null ? null : Number(lesson.number),
          title: title?.trim() || lesson.title,
          author: lesson.author,
          description: description?.trim() ? description : null,
          cycleNumber: lesson.cycle_number === null ? null : Number(lesson.cycle_number),
          cycleTitle: cycleTitle?.trim() ? cycleTitle : null,
          pdfUrl: lesson.pdf_url,
          pageUrl: lesson.page_url,
          thumbUrl: lesson.thumb_url,
        },
        locale,
        translationStatus,
        version,
        hasText: blocks.length > 0 || paragraphs.length > 0,
        formatSource,
        paragraphs,
        blocks,
      },
    };
  } catch (error) {
    console.error("[fundamentos] lesson failed", error);
    return { status: 503, body: { ok: false, error: "lesson_unavailable" } };
  }
}

// ---------------------------------------------------------------------------
// Lesson quiz (board idea #6 — pilot cycles from fundConfig.quizPilotCycles, pt)
// ---------------------------------------------------------------------------

export const fundamentosQuizAttemptSchema = z.object({
  /** Chosen option index per question, in order; null (or -1) = unanswered. */
  answers: z.array(z.number().int().min(-1).max(3).nullable()).length(QUIZ_QUESTIONS_PER_LESSON),
  locale: z.string().max(32).optional(),
});

/**
 * Public quiz for a lesson: the questions WITHOUT the answer key (the
 * server scores attempts). Generates + stores the quiz on first request
 * when missing — bounded exactly like lesson translation (stored once,
 * daily generation quota). Drafts are served only for pilot-cycle
 * lessons, flagged `status: "pilot"`; published quizzes serve anywhere.
 */
export async function getFundamentosQuiz(
  lessonKeyRaw: string,
  localeRaw?: string | null,
): Promise<{ status: number; body: unknown }> {
  const parsed = fundLessonKeySchema.safeParse(lessonKeyRaw);
  if (!parsed.success) return { status: 404, body: { ok: false, error: "lesson_not_found" } };
  const locale = normalizeFundLocale(localeRaw);
  try {
    const sql = await getSql();
    const ensured = await ensureLessonQuiz(sql, parsed.data, locale);
    if (!ensured) return { status: 404, body: { ok: false, error: "quiz_unavailable" } };
    return { status: 200, body: quizPublicPayload(ensured, parsed.data, locale) };
  } catch (error) {
    console.error("[fundamentos] quiz fetch failed", error);
    return { status: 503, body: { ok: false, error: "quiz_unavailable" } };
  }
}

/** Score + persist an attempt for the signed-in user; reveals the key only now. */
export async function submitFundamentosQuizAttempt(
  userId: string,
  lessonKeyRaw: string,
  payload: z.infer<typeof fundamentosQuizAttemptSchema>,
): Promise<{ status: number; body: unknown }> {
  const parsed = fundLessonKeySchema.safeParse(lessonKeyRaw);
  if (!parsed.success) return { status: 404, body: { ok: false, error: "lesson_not_found" } };
  const locale = normalizeFundLocale(payload.locale);
  try {
    const sql = await getSql();
    const answers = payload.answers.map((a) => (a === null || a < 0 ? null : a));
    const result = await recordQuizAttempt(sql, userId, parsed.data, locale, answers);
    if (!result) return { status: 404, body: { ok: false, error: "quiz_unavailable" } };
    const { perQuestion, ...rest } = result;
    return {
      status: 200,
      body: {
        ok: true,
        lessonKey: parsed.data,
        locale,
        correctCount: rest.correctCount,
        points: rest.points,
        completed: rest.completed,
        perQuestion: result.reveal.map((r, i) => ({
          correct: perQuestion[i],
          correctIndex: r.correctIndex,
          justification: r.justification,
        })),
        progress: rest.progress,
      },
    };
  } catch (error) {
    console.error("[fundamentos] quiz attempt failed", error);
    return { status: 503, body: { ok: false, error: "quiz_unavailable" } };
  }
}

/** Per-lesson quiz progress + points total for the signed-in user. */
export async function getFundamentosQuizProgress(userId: string) {
  const sql = await getSql();
  const { lessons, totalPoints } = await quizProgressForUser(sql, userId);
  return { ok: true as const, lessons, totalPoints };
}
