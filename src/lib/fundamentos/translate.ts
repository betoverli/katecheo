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

/**
 * Human-readable reason a candidate reply failed validation. The batch
 * salvage path logs this so a rejected batch is never a silent mystery:
 * before this existed, one mangled segment discarded its whole batch
 * nightly with no trace of which segment or why.
 */
export function describeValidationFailure(source: string[], candidate: unknown): string {
  if (!Array.isArray(candidate)) return "reply was not an array of translations";
  if (candidate.length !== source.length) {
    return `expected ${source.length} translations, received ${candidate.length}`;
  }
  for (let i = 0; i < source.length; i++) {
    const value = candidate[i];
    if (typeof value !== "string") return `segment ${i + 1} was not a string`;
    const text = value.replace(/\s+/g, " ").trim();
    if (!text) return `segment ${i + 1} came back empty`;
    if (source[i].length >= 80) {
      const ratio = text.length / source[i].length;
      if (ratio < 0.3 || ratio > 3) {
        return `segment ${i + 1} length ratio ${ratio.toFixed(2)} outside 0.3-3 (source ${source[i].length} chars, translation ${text.length} chars)`;
      }
    }
  }
  return "unknown validation failure";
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
  /**
   * Optional plain-text single-segment call (plain prompt, plain-text
   * reply — no structured output). Last resort for a segment isolated by
   * batch salvage, and the batch-wide fallback when the structured batched
   * call throws: a gateway that keeps failing `Output.object` requests
   * ("No output generated") often answers plain text fine. Returns the raw
   * translation text (a one-element array also works). With
   * `simplePrompt`, the call uses a bare "Translate to X:" prompt with no
   * instructions — the retry for a segment whose plain-text reply came
   * back empty.
   */
  generateSolo?: (text: string, locale: Exclude<Locale, "pt">, opts?: { simplePrompt?: boolean }) => Promise<unknown>;
  /**
   * Optional LAST-RESORT single-segment call on a model from a different
   * provider family than `generate`/`generateSolo`. Fires only for one
   * segment at a time, and only after the primary model's plain-text
   * attempts (instructed prompt AND bare-prompt retry) both returned
   * nothing usable for that segment — never for batches, never as a
   * primary path. Returns the raw translation text, like `generateSolo`.
   */
  generateSoloAlt?: (text: string, locale: Exclude<Locale, "pt">) => Promise<unknown>;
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
    const now = opts.now ?? Date.now;
    const deadline = now() + (opts.generateDeadlineMs ?? TRANSLATE_DEFAULT_DEADLINE_MS);

    const saveTranslated = async (entries: Array<{ hash: string; text: string }>, translated: string[]) => {
      const rows = entries.map((entry, j) => ({ hash: entry.hash, text: translated[j] }));
      for (const row of rows) resolved.set(row.hash, row.text);
      await deps.writeCache(rows, target).catch(() => undefined);
    };

    /** The usable text of a plain-text reply ("" when it came back empty or unusable). */
    const soloReplyText = (candidate: unknown): string => {
      const value = Array.isArray(candidate) ? candidate[0] : candidate;
      return typeof value === "string" ? value.replace(/\s+/g, " ").trim() : "";
    };

    /**
     * LAST RESORT, one rung below the plain-text solo: a single attempt on
     * a different model family (deps.generateSoloAlt) for a segment the
     * primary model returned nothing usable for on both plain-text prompts
     * (and on any batched attempt before that). Production's hard case: a
     * scripture fragment opening with a superscript verse number came back
     * empty from the primary model under every prompt — a different model
     * is a genuinely different chance, where a third prompt on the same
     * model is not. Same validation as every other path, and the attempt
     * and its outcome are always logged, so the segment's fate is never
     * silent. Fires only from trySoloSegment — never for batches, never
     * as a primary path.
     */
    const tryAltSegment = async (entry: { hash: string; text: string }): Promise<boolean> => {
      if (!deps.generateSoloAlt) return false;
      console.warn(
        `[fundamentos] alternate-model last resort (locale ${target}, segment hash ${entry.hash.slice(0, 12)}): primary model returned nothing usable for this segment`,
      );
      try {
        const candidate = await deps.generateSoloAlt(entry.text, target);
        const asArray = Array.isArray(candidate) ? candidate : [candidate];
        const alt = validateTranslations([entry.text], asArray);
        if (alt) {
          await saveTranslated([entry], alt);
          console.warn(
            `[fundamentos] alternate model recovered a segment (locale ${target}, segment hash ${entry.hash.slice(0, 12)})`,
          );
          return true;
        }
        console.warn(
          `[fundamentos] alternate model also rejected (locale ${target}, segment hash ${entry.hash.slice(0, 12)}): ${describeValidationFailure([entry.text], asArray)}`,
        );
      } catch (error) {
        console.warn(
          `[fundamentos] alternate model threw (locale ${target}, segment hash ${entry.hash.slice(0, 12)}): ${error instanceof Error ? error.message : String(error)}`,
        );
      }
      return false;
    };

    /**
     * One plain-text attempt at a single segment (the generateSolo dep),
     * validated by the same rules as the batched path. Returns true when a
     * translation was saved. Serves as the last resort for an isolated
     * segment and as the per-segment fallback for a batch whose structured
     * call threw.
     *
     * An empty reply gets one retry with a bare prompt: production showed
     * fragment segments (a citation opening with a superscript verse
     * number) coming back empty under the instruction-laden prompt, while
     * a bare "Translate to X:" is a different enough request to stand a
     * chance. The retry's outcome is logged either way. A segment that
     * still has nothing usable after both prompts (empty, throw, or a
     * reply validation rejects) gets one final attempt on a different
     * model family — see tryAltSegment.
     */
    const trySoloSegment = async (entry: { hash: string; text: string }): Promise<boolean> => {
      if (deps.generateSolo) {
        try {
          let candidate = await deps.generateSolo(entry.text, target);
          if (!soloReplyText(candidate)) {
            let retry: unknown;
            let retryFailed = false;
            try {
              retry = await deps.generateSolo(entry.text, target, { simplePrompt: true });
            } catch (error) {
              console.warn(
                `[fundamentos] solo simple-prompt retry threw (locale ${target}, segment hash ${entry.hash.slice(0, 12)}): ${error instanceof Error ? error.message : String(error)}`,
              );
              retryFailed = true;
            }
            if (!retryFailed) {
              if (!soloReplyText(retry)) {
                console.warn(
                  `[fundamentos] solo simple-prompt retry also came back empty (locale ${target}, segment hash ${entry.hash.slice(0, 12)})`,
                );
                retryFailed = true;
              } else {
                console.warn(
                  `[fundamentos] solo simple-prompt retry recovered a segment (locale ${target}, segment hash ${entry.hash.slice(0, 12)})`,
                );
                candidate = retry;
              }
            }
            if (retryFailed) return tryAltSegment(entry);
          }
          const asArray = Array.isArray(candidate) ? candidate : [candidate];
          const solo = validateTranslations([entry.text], asArray);
          if (solo) {
            await saveTranslated([entry], solo);
            return true;
          }
          console.warn(
            `[fundamentos] solo fallback also rejected (locale ${target}, segment hash ${entry.hash.slice(0, 12)}): ${describeValidationFailure([entry.text], asArray)}`,
          );
        } catch (error) {
          console.warn(
            `[fundamentos] solo fallback threw (locale ${target}, segment hash ${entry.hash.slice(0, 12)}): ${error instanceof Error ? error.message : String(error)}`,
          );
        }
      }
      // Both plain-text prompts on the primary model failed this segment:
      // one last attempt on a different model family before it stays
      // Portuguese for this request.
      return tryAltSegment(entry);
    };

    /**
     * Run the plain-text path over a group, one segment at a time, while
     * the deadline allows. Returns the segments it could not save
     * (including any it never reached before the deadline); what was saved
     * stays cached and the rest warms on a later request.
     */
    const soloSweep = async (
      entries: Array<{ hash: string; text: string }>,
    ): Promise<Array<{ hash: string; text: string }>> => {
      const unsaved: Array<{ hash: string; text: string }> = [];
      for (let i = 0; i < entries.length; i++) {
        if (now() > deadline) {
          unsaved.push(...entries.slice(i));
          break;
        }
        if (!(await trySoloSegment(entries[i]))) unsaved.push(entries[i]);
      }
      return unsaved;
    };

    /**
     * Per-request: has the structured batched call thrown yet in this
     * request? Once it has, it keeps throwing for this lesson's content at
     * every batch size — in production the stuck lessons failed 100% of
     * structured attempts with "No output generated", and each doomed
     * attempt (two per batch, seconds apiece) burned the request deadline
     * before the plain-text path could advance, so the same batch
     * repeated request after request without shrinking. From the first
     * throw on, the remaining groups of this request go straight to
     * plain text; the first group of a fresh request still tries the
     * structured path once. Only set when the plain-text dep exists —
     * without it the structured retries are the only path and stay
     * untouched.
     */
    let structuredDown = false;

    /**
     * Translate one group of segments, salvaging per segment on failure.
     * A rejected batch used to be dropped whole and silently — and with
     * temperature 0 the model mangles the same batch the same way on every
     * later request, so one bad segment kept its whole batch (and its
     * lesson) "partial" forever. Now the salvage splits by failure kind:
     * - Validation failure (a reply came back but does not line up 1:1):
     *   the group is bisected until the offending segment is isolated; the
     *   good segments save normally, only the poisoned one stays
     *   Portuguese — after one solo fallback attempt.
     * - The call threw (e.g. the gateway's structured-output path failing
     *   with "No output generated" at every batch size): bisecting would
     *   only throw again in every sub-batch and burn the request deadline
     *   on retries, so the group goes straight to the plain-text path,
     *   one segment at a time, while the deadline allows.
     * - The structured call already threw earlier in this request: the
     *   group goes straight to the plain-text path without spending any
     *   structured attempt on it (see structuredDown above).
     * Every rejection is logged with its reason.
     */
    const translateGroup = async (entries: Array<{ hash: string; text: string }>): Promise<void> => {
      if (structuredDown && deps.generateSolo) {
        await soloSweep(entries);
        return;
      }
      const source = entries.map((e) => e.text);
      let translated: string[] | null = null;
      let failure = "no attempt made";
      let failureWasThrow = false;
      for (let attempt = 0; attempt < 2 && !translated; attempt++) {
        if (attempt > 0 && structuredDown) break; // a concurrent group proved the path down; don't spend the retry
        try {
          const candidate = await deps.generate(source, target);
          translated = validateTranslations(source, candidate);
          if (!translated) {
            failure = describeValidationFailure(source, candidate);
            failureWasThrow = false;
          }
        } catch (error) {
          failure = `generate threw: ${error instanceof Error ? error.message : String(error)}`;
          failureWasThrow = true;
          if (deps.generateSolo) {
            // Plain text takes over from here: a second structured
            // attempt on this batch would only burn deadline.
            structuredDown = true;
            break;
          }
        }
      }
      if (translated) {
        await saveTranslated(entries, translated);
        return;
      }
      console.warn(
        `[fundamentos] translation batch rejected (locale ${target}, ${entries.length} segment(s)): ${failure}; ` +
          `first segment hash ${entries[0].hash.slice(0, 12)} "${source[0].slice(0, 80)}"`,
      );
      if (entries.length === 1) {
        await trySoloSegment(entries[0]);
        return;
      }
      let pending = entries;
      if (failureWasThrow && deps.generateSolo) {
        const unsaved = await soloSweep(entries);
        if (!unsaved.length) return;
        if (unsaved.length === 1) return; // it already had its solo attempt above
        pending = unsaved;
      }
      // Once the structured path is down, sub-batches would only throw
      // again (or re-run solo on segments that just had it): leave the
      // leftovers for a later request instead of burning the deadline.
      if (structuredDown) return;
      if (now() > deadline) return; // leave the rest for a later request
      const mid = Math.ceil(pending.length / 2);
      await translateGroup(pending.slice(0, mid));
      if (now() > deadline) return;
      await translateGroup(pending.slice(mid));
    };

    let next = 0;
    const worker = async () => {
      while (next < batches.length) {
        if (now() > deadline) break;
        const batch = batches[next++];
        await translateGroup(batch.map((i) => generateSlice[i]));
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
