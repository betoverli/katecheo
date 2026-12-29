/**
 * Server wiring for Fundamentos content translation: fund_translations cache
 * table + AI call + daily budget. The orchestration lives in translate.ts
 * (pure, unit-tested with fakes); this file only supplies the real deps.
 *
 * Same AI mechanism as ask.server.ts: `generateText` from the Vercel AI SDK
 * with a gateway model string (fundConfig.translateModel, defaulting to the
 * chat model) and a structured Output.object reply.
 *
 * Contract: never throws to the caller and never blocks reading. Any failure
 * — cache table not migrated yet, daily budget exhausted, AI error, malformed
 * model reply — leaves those segments in Portuguese and reports status
 * "partial"/"fallback". Only validated translations are cached.
 */
import { generateText, Output } from "ai";
import { z } from "zod";
import type { Sql } from "@/lib/db";
import type { Locale } from "@/lib/bible/books";
import { consumeQuota } from "@/lib/rate-limit";
import { fundConfig } from "./config";
import {
  sourceHash,
  TRANSLATE_LANG_NAME,
  translatePrompt,
  translateSegments,
  translateSystemPrompt,
  type TranslateOptions,
  type TranslateResult,
} from "./translate";

export type { TranslateOptions, TranslateResult };

const DAY_MS = 24 * 60 * 60 * 1000;

async function generateWithAi(segments: string[], locale: Exclude<Locale, "pt">): Promise<unknown> {
  const result = await generateText({
    model: fundConfig.translateModel,
    system: translateSystemPrompt(locale),
    prompt: translatePrompt(segments),
    output: Output.object({
      schema: z.object({
        translations: z.array(z.string()).describe("uma tradução por segmento, na mesma ordem"),
      }),
    }),
    temperature: 0,
    maxRetries: 1,
    // A slow gateway must not hold the catalog hostage; on abort the
    // segment stays Portuguese and a later request retries it.
    abortSignal: AbortSignal.timeout(25_000),
    // Translation needs no reasoning budget; keep it cheap and fast.
    providerOptions: { google: { thinkingConfig: { thinkingBudget: 0 } } },
  });
  return result.output?.translations;
}

/**
 * Solo fallback for a segment isolated by batch salvage: a plain prompt and
 * a plain-text reply, so a segment the structured batched path keeps
 * mangling (merged/split replies, marker drift) still gets translated.
 * With `simplePrompt`, the prompt is a bare "Translate to X:" — the retry
 * for a segment whose instructed plain-text reply came back empty.
 */
async function generateSoloWithAi(
  text: string,
  locale: Exclude<Locale, "pt">,
  opts?: { simplePrompt?: boolean },
): Promise<unknown> {
  const result = await generateText({
    model: fundConfig.translateModel,
    system: opts?.simplePrompt
      ? `Translate to ${TRANSLATE_LANG_NAME[locale]}:`
      : [
          `Translate the following Brazilian Portuguese text into ${TRANSLATE_LANG_NAME[locale]}.`,
          "Return only the translation — no commentary, no quotes, no preamble.",
          "Translate completely and literally in meaning: do not summarise, shorten, or expand.",
          "Keep Bible references (book names in the target language's usual form, chapter/verse numbers unchanged), numbers, proper names, and formatting markers like [[strong]]...[[/strong]] intact around the translated words they wrap.",
        ].join("\n"),
    prompt: text,
    temperature: 0,
    maxRetries: 1,
    abortSignal: AbortSignal.timeout(25_000),
    providerOptions: { google: { thinkingConfig: { thinkingBudget: 0 } } },
  });
  return result.text;
}

/**
 * Last-resort solo on a different model family (fundConfig.translateAltModel
 * — an OpenAI model, vs the primary Google one), wired as the final rung of
 * the solo path: a segment that comes back empty from the primary model
 * under both plain-text prompts gets one bare-prompt attempt here. Plain
 * text, single segment, never batches.
 */
async function generateSoloAltWithAi(
  text: string,
  locale: Exclude<Locale, "pt">,
): Promise<unknown> {
  const result = await generateText({
    model: fundConfig.translateAltModel,
    system: `Translate to ${TRANSLATE_LANG_NAME[locale]}:`,
    prompt: text,
    temperature: 0,
    maxRetries: 1,
    abortSignal: AbortSignal.timeout(25_000),
  });
  return result.text;
}

/** Concurrent first requests for the same content share one translation run (per instance). */
const inFlight = new Map<string, Promise<TranslateResult>>();

export async function translateTexts(sql: Sql, texts: string[], locale: Locale, opts: TranslateOptions = {}): Promise<TranslateResult> {
  if (locale === "pt") return translateSegments(texts, locale, unreachableDeps);
  const key = `${locale}:${opts.maxGenerateSegments ?? ""}:${sourceHash(texts.join("\n"))}`;
  const existing = inFlight.get(key);
  if (existing) return existing;
  const run = translateSegments(texts, locale, {
    readCache: async (hashes, target) => {
      const rows = await sql<{ source_hash: string; translated_text: string }>`
        select source_hash, translated_text from fund_translations
        where locale = ${target} and source_hash = any(${hashes})`;
      return new Map(rows.map((r) => [r.source_hash, r.translated_text]));
    },
    writeCache: async (rows, target) => {
      for (const row of rows) {
        await sql`
          insert into fund_translations (source_hash, locale, translated_text, model)
          values (${row.hash}, ${target}, ${row.text}, ${fundConfig.translateModel})
          on conflict (source_hash, locale) do update set
            translated_text = excluded.translated_text, model = excluded.model, updated_at = now()`;
      }
    },
    generate: generateWithAi,
    generateSolo: generateSoloWithAi,
    generateSoloAlt: generateSoloAltWithAi,
    budgetAllowed: async () => {
      // Public endpoint: bound the one-time cost of warming the cache.
      // Cache hits are never budget-limited (checked before this is called).
      // Note: consumeQuota uses getSql() internally — same database as `sql` in production.
      const q = await consumeQuota("fund:translate:global", fundConfig.translateDailyLimit, DAY_MS);
      if (!q.allowed) console.warn("[fundamentos] translation daily budget exhausted; serving cache/Portuguese");
      return q.allowed;
    },
  }, opts);
  inFlight.set(key, run);
  try {
    return await run;
  } finally {
    inFlight.delete(key);
  }
}

const unreachableDeps = {
  readCache: async () => new Map<string, string>(),
  writeCache: async () => undefined,
  generate: async () => {
    throw new Error("unreachable for pt");
  },
  budgetAllowed: async () => false,
};
