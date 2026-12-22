/**
 * Block-aware translation segments: the PDF structure is canonical for
 * every locale, so translation runs block by block and inline typography
 * travels inside the segment as markers the model must preserve:
 *
 *   "A palavra [[strong]]katartismos[[/strong]] aparece uma vez."
 *
 * After translation the markers are stripped back into spans. If a reply
 * mangles the markers (unbalanced, invented, dropped), the block falls
 * back to a single plain span — kind, marker and reference pills still
 * survive, only the inline emphasis is lost for that block.
 *
 * Segments are cache-keyed with a version prefix (see translate.ts
 * `cacheKeyPrefix`) so translations cached by the old paragraph pipeline
 * — which lost/mangled formatting — are never served for blocks.
 * blocks-v3: table cells became segments of their own (a table block's
 * fallback text must never be translated as one segment and served as
 * the table).
 */

import type { Locale } from "../bible/books";
import { tableBlockText, type LessonBlock, type LessonSpan, type LessonTableCell } from "./lesson-blocks";
import { findAnswerBibleRefs } from "./refs";

export const BLOCK_TRANSLATE_CACHE_PREFIX = "blocks-v3:";

const MARKER_RE = /\[\[(\/?)(strong|emphasis)\]\]/g;

export function encodeSpansForTranslation(spans: LessonSpan[] | undefined, text: string): string {
  if (!spans || !spans.some((s) => s.marks?.length)) return text;
  return spans
    .map((span) => {
      let out = span.text;
      // Innermost first so nesting stays balanced.
      for (const mark of [...(span.marks ?? [])].reverse()) out = `[[${mark}]]${out}[[/${mark}]]`;
      return out;
    })
    .join("");
}

export function decodeTranslatedSpans(translated: string): { text: string; spans: LessonSpan[] } {
  const spans: LessonSpan[] = [];
  const stack: Array<"strong" | "emphasis"> = [];
  let last = 0;
  let valid = true;
  const pushText = (text: string) => {
    if (!text) return;
    const marks = [...new Set(stack)];
    const prev = spans[spans.length - 1];
    if (prev && JSON.stringify(prev.marks ?? null) === JSON.stringify(marks.length ? marks : null)) prev.text += text;
    else spans.push(marks.length ? { text, marks } : { text });
  };
  for (const match of translated.matchAll(MARKER_RE)) {
    pushText(translated.slice(last, match.index));
    const closing = match[1] === "/";
    const mark = match[2] as "strong" | "emphasis";
    if (closing) {
      if (stack[stack.length - 1] !== mark) valid = false;
      else stack.pop();
    } else stack.push(mark);
    last = match.index + match[0].length;
  }
  pushText(translated.slice(last));
  if (stack.length) valid = false;
  const text = spans.map((s) => s.text).join("").replace(/\s+/g, " ").trim();
  if (!valid || !text) {
    const plain = translated.replace(MARKER_RE, "").replace(/\s+/g, " ").trim();
    return { text: plain, spans: plain ? [{ text: plain }] : [] };
  }
  // Trim span edges to match the trimmed text.
  if (spans.length) {
    spans[0].text = spans[0].text.trimStart();
    spans[spans.length - 1].text = spans[spans.length - 1].text.trimEnd();
  }
  const clean = spans
    .map((s) => ({ ...s, text: s.text.replace(/\s+/g, " ") }))
    .filter((s) => s.text);
  return { text: clean.map((s) => s.text).join(""), spans: clean };
}

/** Where a translation segment came from: a block, or one table cell. */
export type BlockSegmentRef = { block: number; row?: number; col?: number };

/**
 * Segments for a whole lesson: one per block, except tables, where each
 * non-empty cell is its own segment so the grid structure and the cell
 * pills survive translation identically in every locale.
 */
export function blockTranslationSegments(blocks: LessonBlock[]): { segments: string[]; refs: BlockSegmentRef[] } {
  const segments: string[] = [];
  const refs: BlockSegmentRef[] = [];
  blocks.forEach((block, blockIndex) => {
    if (block.kind === "table" && block.table) {
      block.table.rows.forEach((row, rowIndex) => {
        row.forEach((cell, colIndex) => {
          if (!cell.text.trim()) return;
          segments.push(encodeSpansForTranslation(cell.spans, cell.text));
          refs.push({ block: blockIndex, row: rowIndex, col: colIndex });
        });
      });
    } else {
      segments.push(encodeSpansForTranslation(block.spans, block.text));
      refs.push({ block: blockIndex });
    }
  });
  return { segments, refs };
}

/**
 * Rebuild blocks from translated segments. A segment that came back
 * untranslated (budget slice, cache miss) keeps its Portuguese block or
 * cell; references are re-scanned in the target locale so pills carry
 * localised book names. Table fallback text is regenerated from the
 * translated cells.
 */
export function applyBlockTranslations(
  blocks: LessonBlock[],
  segments: string[],
  refs: BlockSegmentRef[],
  translated: Array<string | undefined>,
  locale: Locale,
): LessonBlock[] {
  const out: LessonBlock[] = blocks.map((block) =>
    block.kind === "table" && block.table
      ? { ...block, table: { header: block.table.header, rows: block.table.rows.map((row) => row.map((cell) => ({ ...cell }))) } }
      : block,
  );
  refs.forEach((ref, i) => {
    const text = translated[i];
    if (!text || text === segments[i]) return;
    const decoded = decodeTranslatedSpans(text);
    if (!decoded.text) return;
    const block = out[ref.block];
    if (ref.row !== undefined && ref.col !== undefined && block.table) {
      const cell: LessonTableCell = {
        text: decoded.text,
        spans: decoded.spans,
        refs: findAnswerBibleRefs(decoded.text, locale),
      };
      block.table.rows[ref.row][ref.col] = cell;
    } else {
      out[ref.block] = {
        ...block,
        text: decoded.text,
        spans: decoded.spans,
        refs: findAnswerBibleRefs(decoded.text, locale),
      };
    }
  });
  for (const block of out) {
    if (block.kind === "table" && block.table) {
      block.text = tableBlockText(block.table.rows);
      block.spans = [{ text: block.text }];
      block.refs = [];
    }
  }
  return out;
}
