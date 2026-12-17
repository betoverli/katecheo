/** Native v1: Fundamentos AI Q&A (bearer auth + per-user daily quota) and conversation history. */
import { z } from "zod";
import { getSql, type Sql } from "@/lib/db";
import type { Locale } from "@/lib/bible/books";
import { consumeQuota, peekQuota } from "@/lib/rate-limit";
import { askFundamentos } from "@/lib/fundamentos/ask.server";
import { fundConfig } from "@/lib/fundamentos/config";
import { conversationTitle } from "@/lib/fundamentos/conversation";
import { logUnanswered } from "@/lib/fundamentos/unanswered.server";
import { buildFundCatalog, type FundCatalog } from "@/lib/fundamentos/browse";
import { catalogRows } from "@/lib/fundamentos/store.server";
import {
  appendTurn,
  createConversation,
  deleteConversation,
  findConversation,
  listConversations,
  loadTurns,
} from "@/lib/fundamentos/conversations.server";

const DAY_MS = 24 * 60 * 60 * 1000;

export const fundConversationIdSchema = z.string().trim().min(8).max(64).regex(/^[A-Za-z0-9-]+$/);

export const fundamentosAskSchema = z.object({
  question: z.string().trim().min(3).max(fundConfig.maxQuestionChars),
  locale: z.string().max(32).optional(),
  /** null/absent = new conversation (created on the first answered question). */
  conversationId: fundConversationIdSchema.nullable().optional(),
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
  const limit = fundConfig.dailyLimit;
  let existing: Awaited<ReturnType<typeof findConversation>> = null;
  if (payload.conversationId) {
    existing = await findConversation(sql, userId, payload.conversationId);
    if (!existing) return { status: 404, body: { ok: false, error: "conversation_not_found" } };
  }
  let quota: { remaining: number; resetAt: string | null } = { remaining: limit, resetAt: null };
  if (opts.quota !== false) {
    const q = await consumeQuota(quotaKey(userId), limit, DAY_MS);
    quota = { remaining: q.remaining, resetAt: q.resetAt };
    if (!q.allowed) {
      return { status: 429, body: { ok: false, error: "daily_limit", limit, remaining: 0, resetAt: q.resetAt } };
    }
  }
  const locale = normalizeFundLocale(payload.locale);
  const started = Date.now();
  try {
    const history = existing ? await loadTurns(sql, existing.id) : [];
    // Diagnostics are always computed (refusal log) but only returned to the admin route.
    const { debug, ...result } = await askFundamentos(sql, payload.question, locale, { history, debug: true });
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

export async function askFundamentosForUser(
  userId: string,
  payload: z.infer<typeof fundamentosAskSchema>,
): Promise<{ status: number; body: unknown }> {
  return converseForUser(await getSql(), userId, payload);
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
let catalogCache: { at: number; value: FundCatalog } | null = null;

export async function fundamentosCatalog(
  sql?: Sql,
  now: number = Date.now(),
): Promise<{ status: number; body: FundCatalog | { ok: false; error: string } }> {
  if (!sql && catalogCache && now - catalogCache.at < CATALOG_TTL_MS) {
    return { status: 200, body: catalogCache.value };
  }
  try {
    const { lessons, sources } = await catalogRows(sql ?? (await getSql()));
    const value = buildFundCatalog(lessons, sources);
    if (!sql) catalogCache = { at: now, value };
    return { status: 200, body: value };
  } catch (error) {
    console.error("[fundamentos] catalog failed", error);
    // Serve the last good catalog when the database hiccups; otherwise a clean 503.
    if (!sql && catalogCache) return { status: 200, body: catalogCache.value };
    return { status: 503, body: { ok: false, error: "catalog_unavailable" } };
  }
}
