/**
 * Pure helpers for Fundamentos content translation (pt → en/es).
 * The I/O half (cache table + AI call) lives in translate.server.ts,
 * mirroring the browse.ts / store.server.ts split.
 *
 * Translation is segment-based: every translatable string (a lesson title,
 * a description, one paragraph) is keyed by the SHA-256 of its Portuguese
 * source. Re-ingesting a lesson only re-translates the segments that
 * actually changed, and repeated segments (cycle titles, headings) are
 * translated once across the whole catalog.
 */
import { createHash } from "node:crypto";
import type { Locale } from "@/lib/bible/books";

export type TranslationStatus = "original" | "translated" | "partial" | "fallback";

// Sized so one batch's output reliably lands inside the AI abort window:
// 8000-char batches of lesson paragraphs regularly timed out and the whole
// batch stayed Portuguese forever (retry hit the same wall).
export const TRANSLATE_BATCH_MAX_CHARS = 4000;
export const TRANSLATE_BATCH_MAX_SEGMENTS = 20;
/** Hard bound per request so a pathological lesson cannot fan out unbounded AI calls. */
export const TRANSLATE_MAX_SEGMENTS = 600;

export function sourceHash(text: string): string {
  return createHash("sha256").update(text, "utf8").digest("hex");
}

/** Group segment indexes into batches bounded by chars and count. Order preserved. */
export function planBatches(
  segments: string[],
  maxChars: number = TRANSLATE_BATCH_MAX_CHARS,
  maxSegments: number = TRANSLATE_BATCH_MAX_SEGMENTS,
): number[][] {
  const batches: number[][] = [];
  let current: number[] = [];
  let chars = 0;
  segments.forEach((segment, i) => {
    const len = segment.length;
    if (current.length && (chars + len > maxChars || current.length >= maxSegments)) {
      batches.push(current);
      current = [];
      chars = 0;
    }
    current.push(i);
    chars += len;
  });
  if (current.length) batches.push(current);
  return batches;
}

/**
 * A model reply is only trusted when it lines up 1:1 with the input:
 * same count, every entry non-empty, and no wild length change on longer
 * segments (a truncated or summarised "translation" must never be cached).
 */
export function validateTranslations(source: string[], candidate: unknown): string[] | null {
  if (!Array.isArray(candidate) || candidate.length !== source.length) return null;
  const out: string[] = [];
  for (let i = 0; i < source.length; i++) {
    const value = candidate[i];
    if (typeof value !== "string") return null;
    const text = value.replace(/\s+/g, " ").trim();
    if (!text) return null;
    if (source[i].length >= 80) {
      const ratio = text.length / source[i].length;
      if (ratio < 0.3 || ratio > 3) return null;
    }
    out.push(text);
  }
  return out;
}

export function translationStatus(locale: Locale, translatedCount: number, totalCount: number): TranslationStatus {
  if (locale === "pt" || totalCount === 0) return "original";
  if (translatedCount === totalCount) return "translated";
  if (translatedCount > 0) return "partial";
  return "fallback";
}

export const TRANSLATE_LANG_NAME: Record<Exclude<Locale, "pt">, string> = {
  en: "English",
  es: "Spanish",
};

export function translateSystemPrompt(locale: Exclude<Locale, "pt">): string {
  return [
    `You are a faithful translator. Translate each numbered segment from Brazilian Portuguese into ${TRANSLATE_LANG_NAME[locale]}.`,
    "Rules:",
    "- Translate completely and literally in meaning: do not summarise, shorten, expand, or add commentary.",
    "- Keep Bible references (book names translated to the target language's usual form, chapter/verse numbers unchanged), numbers, and proper names.",
    "- Keep the tone and register of a Bible-study lesson handout.",
    "- Headings stay headings: short, no added punctuation.",
    "- Formatting markers like [[strong]]...[[/strong]] and [[emphasis]]...[[/emphasis]] wrap emphasised words: keep every marker, in the same order, around the translated words they wrap. Never add, drop, or move markers across segments.",
    "- Return exactly one translation per segment, in the same order.",
  ].join("\n");
}

export function translatePrompt(segments: string[]): string {
  return segments.map((s, i) => `[${i + 1}] ${s}`).join("\n\n");
}

export type TranslateResult = {
  texts: string[];
  status: TranslationStatus;
  translatedCount: number;
  totalCount: number;
};

/** Dependencies injected by translate.server.ts (DB cache, AI, budget) — faked in tests. */
export type TranslateDeps = {
  /** Returns cached translations by source hash; throw {code:"42P01"} when the table is absent. */
  readCache: (hashes: string[], locale: Exclude<Locale, "pt">) => Promise<Map<string, string>>;
  writeCache: (rows: Array<{ hash: string; text: string }>, locale: Exclude<Locale, "pt">) => Promise<void>;
  generate: (segments: string[], locale: Exclude<Locale, "pt">) => Promise<unknown>;
  /** False = daily translation budget exhausted; serve cache/Portuguese only. */
  budgetAllowed: () => Promise<boolean>;
};

function isUndefinedTable(error: unknown): boolean {
  const e = error as { code?: string; message?: string } | null;
  return e?.code === "42P01" || /relation .* does not exist/i.test(String(e?.message ?? ""));
}

const BATCH_CONCURRENCY = 3;

/**
 * Per-request generation bounds. A cold catalog has hundreds of uncached
 * segments; translating them all inline blew past the client timeout and
 * the lessons never loaded. Each request now generates only a bounded
 * slice (the rest stays Portuguese, status "partial") and caches it, so
 * the next request resumes where this one stopped — progressive warming
 * instead of one blocking mega-translation.
 */
export type TranslateOptions = {
  /**
   * Cache-key namespace. Block segments pass a version prefix so cached
   * translations from the old paragraph pipeline (which lost formatting)
   * are invalidated instead of served.
   */
  cacheKeyPrefix?: string;
  /** Max uncached segments to send to the AI in this request. */
  maxGenerateSegments?: number;
  /** Stop starting new AI batches after this long; in-flight batches finish. */
  generateDeadlineMs?: number;
  now?: () => number;
};

export const TRANSLATE_DEFAULT_MAX_GENERATE = 80;
export const TRANSLATE_DEFAULT_DEADLINE_MS = 12_000;

/**
 * Core orchestration: dedupe → cache lookup → batched AI for misses → validate → cache.
 * Never throws for translation failures; untranslated segments stay Portuguese.
 */
export async function translateSegments(
  texts: string[],
  locale: Locale,
  deps: TranslateDeps,
  opts: TranslateOptions = {},
): Promise<TranslateResult> {
  const out = [...texts];
  const translatable = texts
    .map((text, index) => ({ text: text.trim(), index }))
    .filter((s) => s.text.length > 0);
  const totalCount = translatable.length;
  if (locale === "pt" || totalCount === 0) {
    return { texts: out, status: "original", translatedCount: 0, totalCount };
  }
  const target = locale as Exclude<Locale, "pt">;

  const byHash = new Map<string, { text: string; indexes: number[] }>();
  for (const seg of translatable.slice(0, TRANSLATE_MAX_SEGMENTS)) {
    const hash = sourceHash((opts.cacheKeyPrefix ?? "") + seg.text);
    const entry = byHash.get(hash) ?? { text: seg.text, indexes: [] };
    entry.indexes.push(seg.index);
    byHash.set(hash, entry);
  }

  const resolved = new Map<string, string>();
  try {
    for (const [hash, text] of await deps.readCache([...byHash.keys()], target)) {
      if (text?.trim()) resolved.set(hash, text);
    }
  } catch (error) {
    if (isUndefinedTable(error)) {
      // Migration 0035 has not reached this database yet: serve Portuguese
      // rather than paying for uncached AI translation on every request.
      return { texts: out, status: "fallback", translatedCount: 0, totalCount };
    }
    // Other cache errors: fall through and translate (writes are best-effort too).
  }

  const missing = [...byHash.entries()]
    .filter(([hash]) => !resolved.has(hash))
    .map(([hash, entry]) => ({ hash, text: entry.text }));

  const generateSlice = missing.slice(0, opts.maxGenerateSegments ?? TRANSLATE_DEFAULT_MAX_GENERATE);
  if (generateSlice.length && (await deps.budgetAllowed().catch(() => false))) {
    const batches = planBatches(generateSlice.map((m) => m.text));
    const deadline = (opts.now ?? Date.now)() + (opts.generateDeadlineMs ?? TRANSLATE_DEFAULT_DEADLINE_MS);
    let next = 0;
    const worker = async () => {
      while (next < batches.length) {
        if ((opts.now ?? Date.now)() > deadline) break;
        const batch = batches[next++];
        const source = batch.map((i) => generateSlice[i].text);
        let translated: string[] | null = null;
        for (let attempt = 0; attempt < 2 && !translated; attempt++) {
          try {
            translated = validateTranslations(source, await deps.generate(source, target));
          } catch {
            // retry once, then leave Portuguese
          }
        }
        if (!translated) continue;
        const rows = batch.map((segIdx, j) => ({ hash: generateSlice[segIdx].hash, text: translated![j] }));
        for (const row of rows) resolved.set(row.hash, row.text);
        await deps.writeCache(rows, target).catch(() => undefined);
      }
    };
    await Promise.all(Array.from({ length: Math.min(BATCH_CONCURRENCY, batches.length) }, worker));
  }

  let translatedCount = 0;
  for (const [hash, entry] of byHash) {
    const text = resolved.get(hash);
    if (!text) continue;
    for (const index of entry.indexes) {
      out[index] = text;
      translatedCount += 1;
    }
  }
  return { texts: out, status: translationStatus(locale, translatedCount, totalCount), translatedCount, totalCount };
}
