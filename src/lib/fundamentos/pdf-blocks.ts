/**
 * Native lesson reading, formatted from the source PDF itself.
 *
 * Beto's instruction after build 663 ("a formatação está horrível…
 * inutilizável"): always work from the source — "fazer sempre olhando a
 * fonte: PDF". The previous formatter guessed structure from plain text
 * the ingest had kept (lesson-blocks.ts heuristics); measured against
 * L2/L3 it flattened the 01–07 numbered list, shattered the QUADRO tables
 * and the L3 timeline into fake headings, rendered most scripture quotes
 * as plain paragraphs, and left displaced list numbers inline.
 *
 * The apostila PDFs carry the real typography, and it is consistent across
 * cycles/teachers (audited on 16 lessons, L1–L147): body in a light sans
 * at 9pt, scripture quotes in a serif italic, section headings in bold
 * green 9–11pt, bold lead-ins, italic emphasis, numbered-circle list
 * markers (11pt digits in the margin), and graphic tables/timelines in
 * centred caps cells. pdf.js (unpdf) exposes each text item's font id,
 * generic family (serif/sans), size and position — but not the font name —
 * so fonts are classified by behaviour: serif = quote face; a sans whose
 * average glyph width is wide (>= 4.85pt/char at 9pt) or whose ascent is
 * the bold metric is the strong face; the dominant narrow sans is body;
 * a narrower-than-strong but wider-than-body sans is italic emphasis.
 *
 * This module is pure: pdf.server.ts feeds it text items per page and it
 * returns reader blocks with inline spans, list markers and Bible
 * references located for pills. The Portuguese blocks are canonical for
 * every locale — translation happens block by block (see
 * v1-fundamentos.server.ts), never re-derived from translated text.
 */

import type { Locale } from "../bible/books";
import type { LessonBlock, LessonBlockKind, LessonSpan } from "./lesson-blocks";
import { findAnswerBibleRefs } from "./refs";

/** Bump when extraction changes so stored blocks are regenerated. */
export const PDF_BLOCKS_VERSION = 1;

export type PdfTextItem = {
  str: string;
  font: string;
  family: string | null;
  ascent: number | null;
  x: number;
  y: number;
  w: number;
  h: number;
};

export type PdfPageItems = {
  page: number;
  width: number;
  height: number;
  items: PdfTextItem[];
};

type FontClass = "body" | "strong" | "emphasis" | "serif";

type FontStats = {
  font: string;
  family: string | null;
  ascent: number | null;
  chars: number;
  widthAt9: number;
  charsAt9: number;
  cls: FontClass;
};

export function classifyPdfFonts(pages: PdfPageItems[]): Map<string, FontStats> {
  const stats = new Map<string, FontStats>();
  for (const page of pages) {
    for (const item of page.items) {
      const text = item.str.trim();
      if (!text) continue;
      const entry = stats.get(item.font) ?? {
        font: item.font,
        family: item.family,
        ascent: item.ascent,
        chars: 0,
        widthAt9: 0,
        charsAt9: 0,
        cls: "body" as FontClass,
      };
      entry.chars += text.length;
      if (item.h >= 7.6 && item.h <= 10.6) {
        entry.widthAt9 += item.w * (9 / item.h);
        entry.charsAt9 += text.length;
      }
      stats.set(item.font, entry);
    }
  }
  const sans = [...stats.values()].filter((s) => s.family !== "serif");
  const sansChars = sans.reduce((n, s) => n + s.charsAt9, 0) || 1;
  const main = sans.slice().sort((a, b) => b.charsAt9 - a.charsAt9)[0];
  const mainWidth = main && main.charsAt9 ? main.widthAt9 / main.charsAt9 : 4.6;
  for (const entry of stats.values()) {
    const widthPerChar = entry.charsAt9 ? entry.widthAt9 / entry.charsAt9 : null;
    if (entry.family === "serif") entry.cls = "serif";
    else if (entry.ascent !== null && entry.ascent >= 1.07) entry.cls = "strong";
    else if (widthPerChar !== null && widthPerChar >= 4.85) entry.cls = "strong";
    else if (entry === main || (widthPerChar !== null && widthPerChar <= mainWidth + 0.1 && entry.charsAt9 / sansChars >= 0.03)) entry.cls = "body";
    else if (widthPerChar !== null && widthPerChar > mainWidth + 0.1) entry.cls = "emphasis";
    else entry.cls = "body";
  }
  return stats;
}

const FOOTER_ITEM = /^(fundamentos\s*\|\s*li[cç][aã]o\s*\d+|p[aá]g\.?\s*\d+|fundamentos\.me|fundamentosme|contato@fundamentos\.me)$/i;

function isCaps(text: string): boolean {
  const letters = text.replace(/[^\p{L}]/gu, "");
  return letters.length >= 3 && letters === letters.toUpperCase() && letters !== letters.toLowerCase();
}

type Span = PdfTextItem & { cls: FontClass; gap: number };
type Line = {
  page: number;
  y: number;
  x: number;
  endX: number;
  h: number;
  spans: Span[];
  text: string;
  dominant: FontClass;
};

function linesFromPage(page: PdfPageItems, fonts: Map<string, FontStats>): Line[] {
  const items = page.items.filter((item) => {
    const text = item.str.trim();
    if (!text) return false;
    if (FOOTER_ITEM.test(text)) return false;
    if (item.h < 7.6 && !isCaps(text)) return false; // footer / back-page labels
    if (/^(v[ií]deo completo|v[ií]deo resumo|li[cç][aã]o \d+)$/i.test(text)) return false;
    return true;
  });
  items.sort((a, b) => b.y - a.y || a.x - b.x);
  const lines: Line[] = [];
  for (const item of items) {
    let line = lines.find((l) => Math.abs(l.y - item.y) <= 2.5);
    if (!line) {
      line = { page: page.page, y: item.y, x: item.x, endX: item.x + item.w, h: item.h, spans: [], text: "", dominant: "body" };
      lines.push(line);
    }
    line.spans.push({ ...item, cls: fonts.get(item.font)?.cls ?? "body", gap: 0 });
  }
  for (const line of lines) {
    line.spans.sort((a, b) => a.x - b.x);
    let prevEnd: number | null = null;
    for (const span of line.spans) {
      span.gap = prevEnd === null ? 0 : span.x - prevEnd;
      prevEnd = span.x + span.w;
    }
    line.x = Math.min(...line.spans.map((s) => s.x));
    line.endX = Math.max(...line.spans.map((s) => s.x + s.w));
    line.h = Math.max(...line.spans.map((s) => s.h));
    line.text = joinSpans(line.spans.map((s) => ({ text: s.str, gap: s.gap }))).trim();
    const chars = new Map<FontClass, number>();
    for (const span of line.spans) chars.set(span.cls, (chars.get(span.cls) ?? 0) + span.str.trim().length);
    line.dominant = [...chars.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] ?? "body";
  }
  return lines.filter((l) => l.text);
}

function joinSpans(parts: Array<{ text: string; gap: number }>): string {
  let text = "";
  for (const part of parts) {
    const t = part.text.replace(/\s+/g, " ");
    if (!text) text = t.trimStart();
    else if (text.endsWith(" ") || t.startsWith(" ")) text += t;
    else text += (part.gap > 2 ? " " : "") + t;
  }
  return text;
}

/** Cover/intro/back-page boilerplate: the reader header already shows it. */
function isBoilerplate(line: Line): boolean {
  const text = line.text;
  if (/^li[cç][aã]o\s+\d+$/i.test(text)) return true;
  if (text === "Introdução" && line.h > 20) return true;
  if (line.h >= 13) return true; // cover title, intro title, back-page verse
  if (/^por\s+[\p{L} ]+$/iu.test(text) && line.h <= 8.5 && text.length < 60) return true; // author line
  return false;
}

type RawKind = LessonBlockKind | "table" | "strongline" | "emphasispara";
type RawBlock = { kind: RawKind; lines: Line[]; marker: string | null };

function kindOf(line: Line): RawKind {
  if (line.dominant === "serif" && line.h <= 10.6) return "quote";
  if (line.dominant === "strong" && line.h >= 9.4) return "subheading";
  if (line.dominant === "strong" && line.h >= 8.4 && isCaps(line.text)) return line.x > 75 ? "table" : "heading";
  if (line.dominant === "strong" && line.h >= 8.4) return "strongline";
  if (line.h <= 8.4 && isCaps(line.text)) return "table";
  if (line.dominant === "emphasis") return "emphasispara";
  return "body" as RawKind;
}

function normalizeSpans(spans: LessonSpan[]): LessonSpan[] {
  const out: LessonSpan[] = [];
  for (const span of spans) {
    const text = span.text.replace(/\s+/g, " ");
    if (!text) continue;
    const last = out[out.length - 1];
    if (last && JSON.stringify(last.marks ?? null) === JSON.stringify(span.marks ?? null)) last.text += text;
    else out.push(span.marks ? { text, marks: span.marks } : { text });
  }
  if (out.length) {
    out[0].text = out[0].text.trimStart();
    out[out.length - 1].text = out[out.length - 1].text.trimEnd();
  }
  return out.filter((s) => s.text);
}

/** Graphic table/timeline: centred caps cells in 1–2 columns, paired by row. */
function tableBlocks(block: RawBlock, locale: Locale): LessonBlock[] {
  if (block.lines.length === 1 && block.lines[0].spans.length <= 1) {
    const text = block.lines[0].text;
    return [{ kind: "heading", text, spans: [{ text }], refs: findAnswerBibleRefs(text, locale) }];
  }
  const spans = block.lines.flatMap((l) => l.spans.map((s) => ({ ...s, y: l.y, page: l.page }))).filter((s) => s.str.trim());
  const centers = spans.map((s) => s.x + s.w / 2).sort((a, b) => a - b);
  let split: number | null = null;
  let bestGap = 0;
  for (let i = 1; i < centers.length; i++) {
    const gap = centers[i] - centers[i - 1];
    if (gap > bestGap) {
      bestGap = gap;
      split = (centers[i] + centers[i - 1]) / 2;
    }
  }
  const columns =
    split !== null && bestGap > 45
      ? [spans.filter((s) => s.x + s.w / 2 < split!), spans.filter((s) => s.x + s.w / 2 >= split!)]
      : [spans];
  const cellsOf = (column: typeof spans): string[] => {
    const sorted = column.slice().sort((a, b) => b.y - a.y || a.x - b.x);
    const cells: Array<{ parts: string[]; lastY: number; page: number }> = [];
    for (const span of sorted) {
      const last = cells[cells.length - 1];
      if (last && last.page === span.page && last.lastY - span.y <= 15) {
        last.parts.push(span.str.trim());
        last.lastY = span.y;
      } else cells.push({ parts: [span.str.trim()], lastY: span.y, page: span.page });
    }
    return cells.map((c) =>
      c.parts.join(" ").replace(/\s+/g, " ").replace(/(\p{L}) - /gu, "$1").replace(/(\p{L})- /gu, "$1").trim(),
    );
  };
  const columnCells = columns.map(cellsOf);
  const rows = Math.max(...columnCells.map((c) => c.length));
  const out: LessonBlock[] = [];
  for (let r = 0; r < rows; r++) {
    const parts = columnCells.map((c) => c[r]).filter(Boolean);
    if (!parts.length) continue;
    const text = parts.join(" — ");
    out.push({ kind: "highlight", text, spans: [{ text }], refs: findAnswerBibleRefs(text, locale) });
  }
  return out;
}

function blockFromLines(block: RawBlock, locale: Locale): LessonBlock | null {
  const pieces: LessonSpan[] = [];
  block.lines.forEach((line, lineIndex) => {
    if (lineIndex > 0) {
      const soFar = pieces.map((p) => p.text).join("");
      if (/[\p{L}]-$/u.test(soFar) || soFar.endsWith("­")) {
        // Hyphenated across lines ("infi-" / "nita"): rejoin the word.
        const last = pieces[pieces.length - 1];
        if (last) last.text = last.text.replace(/­$/, "").replace(/-$/, "");
      } else if (soFar && !soFar.endsWith(" ")) pieces.push({ text: " " });
    }
    for (const span of line.spans) {
      let text = span.str.replace(/\s+/g, " ");
      const soFar = pieces.map((p) => p.text).join("");
      if (!soFar) text = text.trimStart();
      else if (!soFar.endsWith(" ") && !text.startsWith(" ") && span.gap > 2) text = ` ${text}`;
      if (!text) continue;
      const marks: LessonSpan["marks"] =
        span.cls === "strong" ? ["strong"] : span.cls === "emphasis" || (span.cls === "serif" && block.kind !== "quote") ? ["emphasis"] : undefined;
      pieces.push(marks ? { text, marks } : { text });
    }
  });
  const spans = normalizeSpans(pieces);
  const text = spans.map((s) => s.text).join("");
  if (!text) return null;

  let kind: LessonBlockKind;
  const strongChars = spans.filter((s) => s.marks?.includes("strong")).reduce((n, s) => n + s.text.trim().length, 0);
  const emphasisChars = spans.filter((s) => s.marks?.includes("emphasis")).reduce((n, s) => n + s.text.trim().length, 0);
  if (block.kind === "strongline") {
    // A short bold line is a subheading; a bold caps/numbered line is a
    // highlight item; a long bold question paragraph stays a paragraph
    // with strong spans (the apostila sets reflection questions in bold).
    if (isCaps(text) || /^\d{1,2}[.)]?\s+[\p{Lu}]/u.test(text)) kind = "highlight";
    else if (text.length <= 95) kind = "subheading";
    else if (text.endsWith(":") && text.length <= 140) kind = "highlight";
    else kind = "paragraph";
  } else if (block.kind === "emphasispara") {
    kind =
      emphasisChars >= text.length * 0.85 && (text.startsWith("“") || /\d+\s*[:.]\s*\d+\s*(\|\s*\w+)?$/.test(text))
        ? "quote"
        : "paragraph";
  } else if (block.kind === "table") kind = "highlight";
  else kind = block.kind;
  if (kind === "paragraph" && strongChars >= text.length * 0.9 && text.length <= 95) {
    kind = text.endsWith(":") ? "highlight" : "subheading";
  }
  return {
    kind,
    text,
    spans,
    refs: findAnswerBibleRefs(text, locale),
    ...(block.marker ? { marker: block.marker } : {}),
  };
}

/** Split a very long paragraph/quote at sentence boundaries for the phone. */
function splitLongBlock(block: LessonBlock, locale: Locale): LessonBlock[] {
  if ((block.kind !== "paragraph" && block.kind !== "quote") || block.text.length <= 1100) return [block];
  const sentences: Array<{ start: number; end: number }> = [];
  const re = /[.!?…]["”»']?\s+(?=[\p{Lu}\d"“«(])/gu;
  let match: RegExpExecArray | null;
  let from = 0;
  while ((match = re.exec(block.text))) {
    const end = match.index + match[0].length;
    sentences.push({ start: from, end });
    from = end;
  }
  sentences.push({ start: from, end: block.text.length });
  const chunks: Array<{ start: number; end: number }> = [];
  let chunkStart = 0;
  for (const sentence of sentences) {
    if (sentence.end - chunkStart >= 620 && sentence.start > chunkStart) {
      chunks.push({ start: chunkStart, end: sentence.start });
      chunkStart = sentence.start;
    }
  }
  chunks.push({ start: chunkStart, end: block.text.length });
  if (chunks.length < 2) return [block];
  const spans = block.spans ?? [{ text: block.text }];
  return chunks.map((chunk) => {
    const text = block.text.slice(chunk.start, chunk.end).trim();
    // Slice spans by character offset so marks survive the split.
    const sliced: LessonSpan[] = [];
    let offset = 0;
    for (const span of spans) {
      const spanStart = offset;
      const spanEnd = offset + span.text.length;
      offset = spanEnd;
      const from2 = Math.max(chunk.start, spanStart);
      const to = Math.min(chunk.end, spanEnd);
      if (to > from2) sliced.push(span.marks ? { text: span.text.slice(from2 - spanStart, to - spanStart), marks: span.marks } : { text: span.text.slice(from2 - spanStart, to - spanStart) });
    }
    return { ...block, text, spans: normalizeSpans(sliced), refs: findAnswerBibleRefs(text, locale) };
  });
}

/**
 * Reader blocks from the apostila PDF's own typography. `locale` is the
 * PDF's language (Portuguese) — references are located in the source text;
 * translated blocks re-scan after translation.
 */
export function blocksFromPdfPages(pages: PdfPageItems[], locale: Locale = "pt"): LessonBlock[] {
  const fonts = classifyPdfFonts(pages);
  const lines: Line[] = [];
  const markers: Array<{ text: string; y: number; page: number }> = [];
  for (const page of pages) {
    // Numbered-circle markers are items of their own (11pt digits in the
    // margin); extract before line grouping or they merge into a text line
    // ("…salvar você do 03 inferno…").
    const rest: PdfPageItems = { ...page, items: [] };
    for (const item of page.items) {
      if (/^\d{1,2}$/.test(item.str.trim()) && item.h >= 10.4 && item.h <= 12.5 && item.x < 90) {
        markers.push({ text: item.str.trim(), y: item.y, page: page.page });
      } else rest.items.push(item);
    }
    for (const line of linesFromPage(rest, fonts)) {
      if (!isBoilerplate(line)) lines.push(line);
    }
  }
  // A marker circle is centred on its paragraph: nearest line, then walk
  // up to the paragraph's first line (line spacing ~11pt, paragraph ~22pt).
  const markerByLine = new Map<Line, string>();
  for (const marker of markers) {
    let index = -1;
    let best = Number.POSITIVE_INFINITY;
    lines.forEach((line, i) => {
      if (line.page === marker.page && Math.abs(line.y - marker.y) < best) {
        best = Math.abs(line.y - marker.y);
        index = i;
      }
    });
    if (index < 0 || best > 16) continue;
    while (index > 0 && lines[index - 1].page === marker.page && lines[index - 1].y - lines[index].y <= 15) index--;
    if (!markerByLine.has(lines[index])) markerByLine.set(lines[index], marker.text);
  }

  const raw: RawBlock[] = [];
  let current: RawBlock | null = null;
  const flush = () => {
    if (current && current.lines.length) raw.push(current);
    current = null;
  };
  let prev: Line | null = null;
  for (const line of lines) {
    const kind = kindOf(line);
    const gap = prev && prev.page === line.page ? prev.y - line.y : null;
    const marker = markerByLine.get(line) ?? null;
    const newParagraph = !prev || prev.page !== line.page || (gap !== null && gap > 15) || !!marker;
    if (kind === "subheading" || kind === "heading") {
      if (current && current.kind === kind && !newParagraph && gap !== null && gap <= 16) current.lines.push(line);
      else {
        flush();
        current = { kind, lines: [line], marker: null };
      }
    } else if (kind === "quote") {
      if (current && current.kind === "quote" && prev && prev.page === line.page && gap !== null && gap <= 26 && !marker) current.lines.push(line);
      else {
        flush();
        current = { kind: "quote", lines: [line], marker: null };
      }
    } else if (kind === "table") {
      if (current && current.kind === "table" && prev && prev.page === line.page && gap !== null && gap <= 30) current.lines.push(line);
      else {
        flush();
        current = { kind: "table", lines: [line], marker: null };
      }
    } else if (kind === "strongline") {
      if (current && current.kind === "strongline" && !newParagraph) current.lines.push(line);
      else {
        flush();
        current = { kind: "strongline", lines: [line], marker: null };
      }
    } else {
      const want: RawKind = kind === "emphasispara" ? "emphasispara" : "paragraph";
      if (current && current.kind === want && !newParagraph) current.lines.push(line);
      else if (
        current &&
        current.kind === "quote" &&
        line.text.length < 40 &&
        /\d+\s*[:.]\s*\d+/.test(line.text) &&
        prev &&
        prev.page === line.page &&
        gap !== null &&
        gap <= 26
      ) {
        current.lines.push(line); // citation line under a quote
      } else {
        flush();
        current = { kind: want, lines: [line], marker };
      }
    }
    prev = line;
  }
  flush();

  const converted: Array<LessonBlock & { page: number }> = [];
  for (const block of raw) {
    if (block.kind === "table") {
      for (const b of tableBlocks(block, locale)) converted.push({ ...b, page: block.lines[0].page });
      continue;
    }
    const convertedBlock = blockFromLines(block, locale);
    if (convertedBlock) converted.push({ ...convertedBlock, page: block.lines[0].page });
  }

  // A paragraph/quote split by a page break is one block in the apostila.
  const merged: Array<LessonBlock & { page: number }> = [];
  for (const block of converted) {
    const last = merged[merged.length - 1];
    if (
      last &&
      last.kind === block.kind &&
      (block.kind === "paragraph" || block.kind === "quote") &&
      !block.marker &&
      last.page !== block.page &&
      (/^[\p{Ll}\d]/u.test(block.text) || !/[.!?…]["”»']?$/.test(last.text))
    ) {
      const hyphen = /[\p{L}]-$/u.test(last.text);
      if (hyphen) last.text = last.text.replace(/-$/, "");
      last.text += (hyphen ? "" : " ") + block.text;
      last.spans = normalizeSpans([...(last.spans ?? [{ text: last.text }]), ...(hyphen ? [] : [{ text: " " }]), ...(block.spans ?? [{ text: block.text }])]);
      // Re-derive text from spans so the two never drift apart.
      last.text = (last.spans ?? []).map((s) => s.text).join("");
      last.refs = findAnswerBibleRefs(last.text, locale);
      last.page = block.page;
    } else merged.push(block);
  }

  return merged.flatMap(({ page: _page, ...block }) => splitLongBlock(block, locale));
}
