/** Native v1: Fundamentos AI Q&A (bearer auth + per-user daily quota). */
import { z } from "zod";
import { getSql } from "@/lib/db";
import type { Locale } from "@/lib/bible/books";
import { consumeQuota, peekQuota } from "@/lib/rate-limit";
import { askFundamentos } from "@/lib/fundamentos/ask.server";
import { fundConfig } from "@/lib/fundamentos/config";

const DAY_MS = 24 * 60 * 60 * 1000;

export const fundamentosAskSchema = z.object({
  question: z.string().trim().min(3).max(fundConfig.maxQuestionChars),
  locale: z.string().max(32).optional(),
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

export async function askFundamentosForUser(
  userId: string,
  payload: z.infer<typeof fundamentosAskSchema>,
): Promise<{ status: number; body: unknown }> {
  const limit = fundConfig.dailyLimit;
  const quota = await consumeQuota(quotaKey(userId), limit, DAY_MS);
  if (!quota.allowed) {
    return { status: 429, body: { ok: false, error: "daily_limit", limit, remaining: 0, resetAt: quota.resetAt } };
  }
  const locale = normalizeFundLocale(payload.locale);
  const started = Date.now();
  const sql = await getSql();
  try {
    const result = await askFundamentos(sql, payload.question, locale);
    const latency = Date.now() - started;
    await sql`
      insert into fund_qa_log (user_id, locale, question, covered, lesson_keys, latency_ms, input_tokens, output_tokens)
      values (${userId}, ${locale}, ${payload.question.slice(0, 600)}, ${result.covered},
              ${result.lessons.map((l) => l.lessonKey)}, ${latency}, ${result.usage.inputTokens}, ${result.usage.outputTokens})`.catch(
      (e: unknown) => console.error("[fundamentos] qa log", e),
    );
    return { status: 200, body: { ...result, limit, remaining: quota.remaining, resetAt: quota.resetAt } };
  } catch (error) {
    console.error("[fundamentos] ask failed", error);
    return { status: 502, body: { ok: false, error: "ai_unavailable", limit, remaining: quota.remaining } };
  }
}
