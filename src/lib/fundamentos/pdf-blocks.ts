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
 *
 * Tables: the apostilas draw table cells as filled rectangles (green
 * header ~0.35/0.44/0.16, grey body, no ruling lines), so pdf.server.ts
 * also feeds the filled rectangles from each page's operator list. Cells
 * are grouped into grids by coincident columns/rows; the text whose
 * centre falls inside a cell becomes that cell's text and leaves the
 * normal flow (never duplicated, and the small-type filter that drops
 * footers must not eat cell text — before this, mixed-case tables lost
 * 25–51% of their cell words). Audit of all 146 PDFs (21 Dec 2026):
 * vector tables in L1, L2, L3, L5, L9, L13, L54, L55, L99, L101–L104;
 * L5's only candidate is a callout panel, not a table.
 *
 * Images: content pictures (diagrams, rasterised tables L18/L89–L91,
 * the L71 illustration) are painted image XObjects. pdf.server.ts reads
 * their placements from the operator list, re-encodes the pixels to
 * WebP, hosts them on Vercel Blob and feeds the resolved URLs back in
 * as page images; this module only decides where each image block sits
 * in the reading order (page, then vertical position — a wrapped
 * diagram like L54's lands after the paragraph it wraps) and derives
 * its caption from the neighbouring source text. Template pictures
 * (cover, page-2 header/avatars, back cover) never reach this module:
 * the audit of all 146 PDFs found content images only on interior
 * pages, 26 of them in 11 lessons, and zero decorative ones.
 */

import type { Locale } from "../bible/books";
import { imageBlockText, tableBlockText, type LessonBlock, type LessonBlockKind, type LessonImage, type LessonSpan, type LessonTableCell } from "./lesson-blocks";
import { findAnswerBibleRefs } from "./refs";

/** Bump when extraction changes so stored blocks are regenerated. */
export const PDF_BLOCKS_VERSION = 3;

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
  /** Filled rectangles from the page operator list (table-cell candidates). */
  cells?: PdfCellRect[];
  /** Content images already hosted (URL + encoded size), with placement. */
  images?: PdfPageImage[];
};

/**
 * A filled rectangle in PDF coordinates (origin bottom-left, y up, like
 * text-item baselines): x0/y0 is the bottom-left corner, x1/y1 top-right.
 * `fill` is RGB in 0..1.
 */
export type PdfCellRect = {
  x0: number;
  y0: number;
  x1: number;
  y1: number;
  fill: [number, number, number];
};

export type PdfOperatorList = { fnArray: number[]; argsArray: unknown[][] };
export type PdfOps = Record<string, number>;

type Matrix = [number, number, number, number, number, number];
const IDENTITY: Matrix = [1, 0, 0, 1, 0, 0];

/** outer ∘ inner (inner applies to user coordinates first). */
function compose(outer: Matrix, inner: Matrix): Matrix {
  const [a1, b1, c1, d1, e1, f1] = outer;
  const [a2, b2, c2, d2, e2, f2] = inner;
  return [
    a1 * a2 + c1 * b2,
    b1 * a2 + d1 * b2,
    a1 * c2 + c1 * d2,
    b1 * c2 + d1 * d2,
    a1 * e2 + c1 * f2 + e1,
    b1 * e2 + d1 * f2 + f1,
  ];
}

/** pdf.js hands back plain arrays for some ops and Float32Array for paths. */
function asNumbers(value: unknown): number[] | null {
  if (Array.isArray(value) && value.every((v) => typeof v === "number")) return value as number[];
  if (value instanceof Float32Array || value instanceof Float64Array) return [...value];
  return null;
}

function asMatrix(value: unknown): Matrix | null {
  const numbers = asNumbers(value);
  return numbers && numbers.length === 6 ? (numbers as Matrix) : null;
}

function parseFillColor(fn: number, args: unknown[], ops: PdfOps): [number, number, number] | null {
  const numbers = asNumbers;
  if (fn === ops.setFillRGBColor) {
    const hex = typeof args[0] === "string" ? args[0].match(/^#([0-9a-f]{6})$/i) : null;
    if (hex) {
      const n = parseInt(hex[1], 16);
      return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
    }
    const rgb = numbers(args[0]) ?? numbers(args);
    if (rgb && rgb.length >= 3) {
      const scale = rgb.some((v) => v > 1) ? 255 : 1;
      return [rgb[0] / scale, rgb[1] / scale, rgb[2] / scale];
    }
    return null;
  }
  if (fn === ops.setFillGray) {
    const gray = numbers(args) ?? numbers(args[0]);
    return gray?.length ? [gray[0], gray[0], gray[0]] : null;
  }
  if (fn === ops.setFillCMYKColor) {
    const cmyk = numbers(args) ?? numbers(args[0]);
    if (!cmyk || cmyk.length < 4) return null;
    const [c, m, y, k] = cmyk;
    return [(1 - c) * (1 - k), (1 - m) * (1 - k), (1 - y) * (1 - k)];
  }
  if (fn === ops.setFillColor) {
    const values = numbers(args[0]) ?? numbers(args);
    if (!values?.length) return null;
    if (values.length === 1) return [values[0], values[0], values[0]];
    if (values.length === 3) return [values[0], values[1], values[2]];
    if (values.length >= 4) {
      const [c, m, y, k] = values;
      return [(1 - c) * (1 - k), (1 - m) * (1 - k), (1 - y) * (1 - k)];
    }
  }
  return null;
}

/**
 * Filled axis-aligned rectangles from a page operator list — the table
 * cells of the apostilas (green header, grey body, no ruling lines).
 * Tracks the graphics state that matters: fill colour and the current
 * transform, across save/restore and form XObjects. Curved or stroked
 * paths are not cells. pdf-blocks.ts decides which rectangles form a
 * table; this stays a faithful transcription of what was painted.
 */
export function cellRectsFromOperatorList(list: PdfOperatorList, ops: PdfOps): PdfCellRect[] {
  const fillPaints = new Set(
    [ops.fill, ops.eoFill, ops.fillStroke, ops.eoFillStroke, ops.closeFillStroke, ops.closeEOFillStroke].filter(
      (v) => typeof v === "number",
    ),
  );
  const rects: PdfCellRect[] = [];
  let fill: [number, number, number] = [0, 0, 0];
  let ctm: Matrix = IDENTITY;
  const stack: Array<{ fill: [number, number, number]; ctm: Matrix }> = [];

  for (let i = 0; i < list.fnArray.length; i++) {
    const fn = list.fnArray[i];
    const args = list.argsArray[i] ?? [];
    if (fn === ops.save || fn === ops.paintFormXObjectBegin) {
      stack.push({ fill, ctm });
      if (fn === ops.paintFormXObjectBegin) {
        const matrix = asMatrix(args[0]);
        if (matrix) ctm = compose(ctm, matrix);
      }
    } else if (fn === ops.restore || fn === ops.paintFormXObjectEnd) {
      const state = stack.pop();
      if (state) {
        fill = state.fill;
        ctm = state.ctm;
      }
    } else if (fn === ops.transform) {
      const matrix = asMatrix(args);
      if (matrix) ctm = compose(ctm, matrix);
    } else if (
      fn === ops.setFillRGBColor ||
      fn === ops.setFillGray ||
      fn === ops.setFillCMYKColor ||
      fn === ops.setFillColor
    ) {
      fill = parseFillColor(fn, args, ops) ?? fill;
    } else if (fn === ops.constructPath) {
      const [paint, paths, bbox] = args as [unknown, unknown, unknown];
      if (typeof paint !== "number" || !fillPaints.has(paint)) continue;
      if (!Array.isArray(paths) || paths.length !== 1) continue;
      const pathNumbers = asNumbers(paths[0]);
      const bboxNumbers = asNumbers(bbox);
      if (!pathNumbers || !bboxNumbers || bboxNumbers.length !== 4) continue;
      // Path operators: 0 moveTo, 1 lineTo, 2 curveTo, 3 quadraticCurveTo,
      // 4 closePath. A cell is straight edges only (a rectangle, possibly
      // with collinear extra points); curves are icons/diagrams.
      const path = pathNumbers;
      let straight = true;
      for (let j = 0; j < path.length; ) {
        const op = path[j];
        if (op === 0 || op === 1) j += 3;
        else if (op === 4) j += 1;
        else {
          straight = false;
          break;
        }
      }
      if (!straight) continue;
      const [x0, y0, x1, y1] = bboxNumbers as [number, number, number, number];
      const corners = [
        [x0, y0],
        [x0, y1],
        [x1, y0],
        [x1, y1],
      ].map(([x, y]) => [ctm[0] * x + ctm[2] * y + ctm[4], ctm[1] * x + ctm[3] * y + ctm[5]]);
      const xs = corners.map((c) => c[0]);
      const ys = corners.map((c) => c[1]);
      rects.push({
        x0: Math.min(...xs),
        y0: Math.min(...ys),
        x1: Math.max(...xs),
        y1: Math.max(...ys),
        fill,
      });
    }
  }
  return rects;
}

/**
 * A painted image on a page, in PDF coordinates (origin bottom-left,
 * y up): the axis-aligned box the unit square lands in under the
 * current transform. `id` is the pdf.js object id for image XObjects;
 * inline images carry their pixels directly instead.
 */
export type PdfImagePlacement = {
  id: string | null;
  x0: number;
  y0: number;
  x1: number;
  y1: number;
  pixelWidth: number;
  pixelHeight: number;
  inline?: { width: number; height: number; data: Uint8Array | Uint8ClampedArray; kind: number };
};

/** A content image resolved to its hosted URL, ready to become a block. */
export type PdfPageImage = {
  x0: number;
  y0: number;
  x1: number;
  y1: number;
  url: string;
  /** Encoded pixel dimensions (aspect ratio for the reader). */
  width: number;
  height: number;
};

/**
 * Template vs content, by page — the audit's classification, verified
 * against all 146 apostila PDFs: page 1 is the cover (+ logo), page 2
 * the header banner and teacher avatar(s), the last page the back
 * cover (+ social icons); every painted image on an interior page is
 * teaching content (26 in 11 lessons, none decorative). A size or
 * position heuristic would risk dropping a future small diagram; the
 * template is fixed by page, so the page is the signal.
 */
export function isContentImagePage(page: number, totalPages: number): boolean {
  return page > 2 && page < totalPages;
}

/**
 * Painted images from a page operator list, with placement. Tracks the
 * current transform across save/restore and form XObjects, like
 * cellRectsFromOperatorList. Image masks (stencils painted in the fill
 * colour) are not pictures and are skipped; the audit found only
 * paintImageXObject in the apostilas.
 */
export function imagePlacementsFromOperatorList(list: PdfOperatorList, ops: PdfOps): PdfImagePlacement[] {
  const placements: PdfImagePlacement[] = [];
  const seen = new Set<string>();
  let ctm: Matrix = IDENTITY;
  const stack: Matrix[] = [];

  for (let i = 0; i < list.fnArray.length; i++) {
    const fn = list.fnArray[i];
    const args = list.argsArray[i] ?? [];
    if (fn === ops.save || fn === ops.paintFormXObjectBegin) {
      stack.push(ctm);
      if (fn === ops.paintFormXObjectBegin) {
        const matrix = asMatrix(args[0]);
        if (matrix) ctm = compose(ctm, matrix);
      }
    } else if (fn === ops.restore || fn === ops.paintFormXObjectEnd) {
      ctm = stack.pop() ?? ctm;
    } else if (fn === ops.transform) {
      const matrix = asMatrix(args);
      if (matrix) ctm = compose(ctm, matrix);
    } else if (fn === ops.paintImageXObject || fn === ops.paintInlineImageXObject) {
      // PDF images paint into the unit square under the CTM.
      const corners = [
        [0, 0],
        [0, 1],
        [1, 0],
        [1, 1],
      ].map(([x, y]) => [ctm[0] * x + ctm[2] * y + ctm[4], ctm[1] * x + ctm[3] * y + ctm[5]]);
      const xs = corners.map((c) => c[0]);
      const ys = corners.map((c) => c[1]);
      const box = {
        x0: Math.min(...xs),
        y0: Math.min(...ys),
        x1: Math.max(...xs),
        y1: Math.max(...ys),
      };
      if (box.x1 - box.x0 < 1 || box.y1 - box.y0 < 1) continue;
      let placement: PdfImagePlacement | null = null;
      if (fn === ops.paintImageXObject && typeof args[0] === "string") {
        placement = {
          id: args[0],
          ...box,
          pixelWidth: typeof args[1] === "number" ? args[1] : 0,
          pixelHeight: typeof args[2] === "number" ? args[2] : 0,
        };
      } else if (fn === ops.paintInlineImageXObject) {
        const img = args[0] as PdfImagePlacement["inline"] | undefined;
        if (img && img.width > 0 && img.height > 0 && img.data) {
          placement = { id: null, ...box, pixelWidth: img.width, pixelHeight: img.height, inline: img };
        }
      }
      if (!placement) continue;
      // The same image overpainted at the same spot is one picture.
      const key = [placement.id ?? "inline", box.x0, box.y0, box.x1, box.y1]
        .map((v) => (typeof v === "number" ? Math.round(v * 10) : v))
        .join(",");
      if (seen.has(key)) continue;
      seen.add(key);
      placements.push(placement);
    }
  }
  return placements;
}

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

type RawKind = Exclude<LessonBlockKind, "table" | "image"> | "caps" | "strongline" | "emphasispara";
type RawBlock = { kind: RawKind; lines: Line[]; marker: string | null };

function kindOf(line: Line): RawKind {
  if (line.dominant === "serif" && line.h <= 10.6) return "quote";
  if (line.dominant === "strong" && line.h >= 9.4) return "subheading";
  if (line.dominant === "strong" && line.h >= 8.4 && isCaps(line.text)) return line.x > 75 ? "caps" : "heading";
  if (line.dominant === "strong" && line.h >= 8.4) return "strongline";
  if (line.h <= 8.4 && isCaps(line.text)) return "caps";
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

// MARK: - Vector tables (filled-rectangle cells)

type CellRect = PdfCellRect & { green: boolean };

function isGreenFill(fill: [number, number, number]): boolean {
  return fill[1] > fill[0] + 0.04 && fill[1] > fill[2] + 0.04 && fill[1] < 0.65;
}

/**
 * Filled rectangles that can be table cells: green header or light grey
 * body, cell-sized. White page furniture, full-page backgrounds and
 * panels that contain other candidates (the L5 callout panel with its
 * green label inside) are not cells.
 */
function candidateCells(rects: PdfCellRect[]): CellRect[] {
  const seen = new Set<string>();
  const cells: CellRect[] = [];
  for (const rect of rects) {
    const w = rect.x1 - rect.x0;
    const h = rect.y1 - rect.y0;
    if (w < 25 || h < 10 || w > 330 || h > 160) continue;
    const green = isGreenFill(rect.fill);
    const light = rect.fill.every((v) => v > 0.72) && !rect.fill.every((v) => v > 0.97);
    if (!green && !light) continue;
    const key = [rect.x0, rect.y0, rect.x1, rect.y1].map((v) => Math.round(v)).join(",");
    if (seen.has(key)) continue;
    seen.add(key);
    cells.push({ ...rect, green });
  }
  return cells.filter(
    (cell) =>
      !cells.some(
        (other) =>
          other !== cell &&
          other.x0 >= cell.x0 - 1 &&
          other.x1 <= cell.x1 + 1 &&
          other.y0 >= cell.y0 - 1 &&
          other.y1 <= cell.y1 + 1 &&
          (cell.x1 - cell.x0) * (cell.y1 - cell.y0) > (other.x1 - other.x0) * (other.y1 - other.y0) * 1.2,
      ),
  );
}

function itemCenter(item: PdfTextItem): { x: number; y: number } {
  return { x: item.x + item.w / 2, y: item.y + item.h * 0.3 };
}

function centerInCell(item: PdfTextItem, cell: PdfCellRect, pad = 2): boolean {
  const c = itemCenter(item);
  return c.x >= cell.x0 - pad && c.x <= cell.x1 + pad && c.y >= cell.y0 - pad && c.y <= cell.y1 + pad;
}

/**
 * Group cells into tables. Neighbours share a row (vertical overlap,
 * small horizontal gap) or a column (horizontal overlap, small vertical
 * gap). A larger vertical gap still joins when the columns coincide and
 * no text intervenes — L2's QUADRO 1 last row and L3's 10-row Adão×Adão
 * table are separated that way in the source; two distinct tables with a
 * heading between them must not merge.
 */
function groupCells(cells: CellRect[], items: PdfTextItem[]): CellRect[][] {
  const parent = cells.map((_, i) => i);
  const find = (i: number): number => (parent[i] === i ? i : (parent[i] = find(parent[i])));
  const union = (a: number, b: number) => {
    parent[find(a)] = find(b);
  };
  const flowItems = items.filter(
    (item) => item.str.trim() && !FOOTER_ITEM.test(item.str.trim()) && !cells.some((cell) => centerInCell(item, cell)),
  );
  const neighbours = (a: CellRect, b: CellRect): boolean => {
    const xOverlap = Math.min(a.x1, b.x1) - Math.max(a.x0, b.x0);
    const yOverlap = Math.min(a.y1, b.y1) - Math.max(a.y0, b.y0);
    const hGap = Math.max(a.x0 - b.x1, b.x0 - a.x1);
    const vGap = Math.max(a.y0 - b.y1, b.y0 - a.y1);
    if (yOverlap > 0.5 * Math.min(a.y1 - a.y0, b.y1 - b.y0) && hGap <= 14 && hGap >= -4) return true;
    if (xOverlap > 0.5 * Math.min(a.x1 - a.x0, b.x1 - b.x0) && vGap <= 16 && vGap >= -4) return true;
    return false;
  };
  for (let i = 0; i < cells.length; i++) {
    for (let j = i + 1; j < cells.length; j++) {
      if (neighbours(cells[i], cells[j])) union(i, j);
    }
  }
  const collect = (): CellRect[][] => {
    const groups = new Map<number, CellRect[]>();
    cells.forEach((cell, i) => {
      const root = find(i);
      groups.set(root, [...(groups.get(root) ?? []), cell]);
    });
    return [...groups.values()];
  };
  // Second phase: a row separated by a larger gap (L2 QUADRO 1, L3
  // Adão×Adão) is still the same table when the columns coincide and no
  // text intervenes between the two groups. Checked group-to-group, so
  // a left-aligned paragraph between two tables blocks the merge even
  // though it never reaches the right-hand column.
  const bbox = (group: CellRect[]) => ({
    x0: Math.min(...group.map((c) => c.x0)),
    x1: Math.max(...group.map((c) => c.x1)),
    y0: Math.min(...group.map((c) => c.y0)),
    y1: Math.max(...group.map((c) => c.y1)),
  });
  let merged = true;
  while (merged) {
    merged = false;
    const groups = collect();
    outer: for (let i = 0; i < groups.length; i++) {
      for (let j = i + 1; j < groups.length; j++) {
        const a = bbox(groups[i]);
        const b = bbox(groups[j]);
        const vGap = Math.max(a.y0 - b.y1, b.y0 - a.y1);
        if (vGap <= 16 || vGap > 44) continue;
        const columnsCoincide =
          Math.abs(a.x0 - b.x0) <= 6 &&
          Math.abs(a.x1 - b.x1) <= 6 &&
          clusterValues(groups[i].map((c) => c.x0)).length === clusterValues(groups[j].map((c) => c.x0)).length;
        if (!columnsCoincide) continue;
        const gapTop = Math.min(a.y1, b.y1) === a.y1 ? b.y0 : a.y0;
        const gapBottom = Math.min(a.y1, b.y1);
        const intervening = flowItems.some((item) => {
          const c = itemCenter(item);
          return c.y > gapBottom && c.y < gapTop && c.x >= Math.min(a.x0, b.x0) - 4 && c.x <= Math.max(a.x1, b.x1) + 4;
        });
        if (intervening) continue;
        union(cells.indexOf(groups[i][0]), cells.indexOf(groups[j][0]));
        merged = true;
        break outer;
      }
    }
  }
  return collect();
}

function clusterValues(values: number[], tol = 6): number[] {
  const clusters: number[][] = [];
  for (const value of values.slice().sort((a, b) => a - b)) {
    const last = clusters[clusters.length - 1];
    if (last && Math.abs(value - last[last.length - 1]) <= tol) last.push(value);
    else clusters.push([value]);
  }
  return clusters.map((cluster) => cluster.reduce((n, v) => n + v, 0) / cluster.length);
}

function nearestIndex(clusters: number[], value: number): number {
  let best = 0;
  clusters.forEach((cluster, i) => {
    if (Math.abs(cluster - value) < Math.abs(clusters[best] - value)) best = i;
  });
  return best;
}

/** Cell text from the items inside it, with the PDF's inline typography. */
function cellFromItems(items: PdfTextItem[], fonts: Map<string, FontStats>, locale: Locale): LessonTableCell {
  const sorted = items
    .filter((item) => item.str.trim() && !FOOTER_ITEM.test(item.str.trim()))
    .sort((a, b) => b.y - a.y || a.x - b.x);
  const lines: Array<{ y: number; spans: Span[] }> = [];
  for (const item of sorted) {
    let line = lines.find((l) => Math.abs(l.y - item.y) <= 2.5);
    if (!line) {
      line = { y: item.y, spans: [] };
      lines.push(line);
    }
    line.spans.push({ ...item, cls: fonts.get(item.font)?.cls ?? "body", gap: 0 });
  }
  const pieces: LessonSpan[] = [];
  lines.forEach((line, lineIndex) => {
    line.spans.sort((a, b) => a.x - b.x);
    let prevEnd: number | null = null;
    for (const span of line.spans) {
      span.gap = prevEnd === null ? 0 : span.x - prevEnd;
      prevEnd = span.x + span.w;
    }
    if (lineIndex > 0) {
      const soFar = pieces.map((p) => p.text).join("");
      if (/[\p{L}]-$/u.test(soFar) || soFar.endsWith("\u00ad")) {
        const last = pieces[pieces.length - 1];
        if (last) last.text = last.text.replace(/\u00ad$/, "").replace(/-$/, "");
      } else if (soFar && !soFar.endsWith(" ")) pieces.push({ text: " " });
    }
    for (const span of line.spans) {
      let text = span.str.replace(/\s+/g, " ");
      const soFar = pieces.map((p) => p.text).join("");
      if (!soFar) text = text.trimStart();
      else if (!soFar.endsWith(" ") && !text.startsWith(" ") && span.gap > 2) text = ` ${text}`;
      if (!text) continue;
      const marks: LessonSpan["marks"] =
        span.cls === "strong" ? ["strong"] : span.cls === "emphasis" || span.cls === "serif" ? ["emphasis"] : undefined;
      pieces.push(marks ? { text, marks } : { text });
    }
  });
  const spans = normalizeSpans(pieces);
  const text = spans.map((s) => s.text).join("");
  return { text, spans, refs: findAnswerBibleRefs(text, locale) };
}

type ExtractedTable = { block: LessonBlock; y: number };

/**
 * Tables on one page plus the text items they consumed. A group that is
 * not a real grid (1 column stacked highlights, a single callout box, a
 * sparse arrangement) is rejected and its text stays in the normal flow.
 */
function tablesFromPage(
  page: PdfPageItems,
  fonts: Map<string, FontStats>,
  locale: Locale,
): { tables: ExtractedTable[]; consumed: Set<PdfTextItem> } {
  const consumed = new Set<PdfTextItem>();
  const tables: ExtractedTable[] = [];
  const cells = candidateCells(page.cells ?? []);
  if (!cells.length) return { tables, consumed };

  for (const group of groupCells(cells, page.items)) {
    const rowTops = clusterValues(group.map((c) => c.y1)).sort((a, b) => b - a);
    const colLefts = clusterValues(group.map((c) => c.x0));
    const cols = colLefts.length;
    if (cols < 2 || rowTops.length < 2) continue;

    const tableWidth = Math.max(...group.map((c) => c.x1)) - Math.min(...group.map((c) => c.x0));
    const grid = new Map<string, { rect: CellRect; items: PdfTextItem[] }>();
    for (const rect of group) {
      const key = `${nearestIndex(rowTops, rect.y1)}:${nearestIndex(colLefts, rect.x0)}`;
      const existing = grid.get(key);
      if (!existing || (rect.x1 - rect.x0) * (rect.y1 - rect.y0) > (existing.rect.x1 - existing.rect.x0) * (existing.rect.y1 - existing.rect.y0)) {
        grid.set(key, { rect, items: [] });
      }
    }
    const rects = [...grid.values()].map((entry) => entry.rect);
    for (const item of page.items) {
      if (!item.str.trim()) continue;
      const containing = rects
        .filter((rect) => centerInCell(item, rect))
        .sort((a, b) => (a.x1 - a.x0) * (a.y1 - a.y0) - (b.x1 - b.x0) * (b.y1 - b.y0))[0];
      if (!containing) continue;
      const entry = [...grid.values()].find((e) => e.rect === containing);
      entry?.items.push(item);
    }

    const rows: LessonTableCell[][] = [];
    const rowRects: CellRect[][] = [];
    let slots = 0;
    let filled = 0;
    for (let r = 0; r < rowTops.length; r++) {
      const entries = [...grid.entries()]
        .filter(([key]) => Number(key.split(":")[0]) === r)
        .map(([key, entry]) => ({ col: Number(key.split(":")[1]), ...entry }))
        .sort((a, b) => a.col - b.col);
      const isSpanRow =
        entries.length === 1 && entries[0].rect.x1 - entries[0].rect.x0 >= 0.8 * tableWidth;
      if (isSpanRow) {
        rows.push([cellFromItems(entries[0].items, fonts, locale)]);
        rowRects.push([entries[0].rect]);
        continue;
      }
      slots += cols;
      filled += entries.length;
      const row: LessonTableCell[] = Array.from({ length: cols }, () => ({ text: "", spans: [], refs: [] }));
      const rectRow: CellRect[] = [];
      for (const entry of entries) {
        row[entry.col] = cellFromItems(entry.items, fonts, locale);
        rectRow.push(entry.rect);
      }
      rows.push(row);
      rowRects.push(rectRow);
    }

    const allCells = rows.flat();
    const nonEmpty = allCells.filter((cell) => cell.text.trim()).length;
    if (nonEmpty < 4 || nonEmpty < allCells.length * 0.5) continue;
    if (slots > 0 && filled / slots < 0.6) continue;

    const firstRow = rows[0] ?? [];
    const firstRects = rowRects[0] ?? [];
    const greenFirst = firstRects.length > 0 && firstRects.filter((rect) => rect.green).length > firstRects.length / 2;
    const capsFirst =
      firstRow.length > 1 &&
      firstRow.every((cell) => !cell.text.trim() || isCaps(cell.text)) &&
      !(rows[1] ?? []).every((cell) => !cell.text.trim() || isCaps(cell.text));
    const text = tableBlockText(rows);
    tables.push({
      y: Math.max(...group.map((c) => c.y1)),
      block: {
        kind: "table",
        text,
        spans: [{ text }],
        refs: [],
        table: { header: greenFirst || capsFirst, rows },
      },
    });
    for (const entry of grid.values()) for (const item of entry.items) consumed.add(item);
  }
  return { tables, consumed };
}

/**
 * Centred caps lines that are not a vector table (stacked 1-column
 * groups, single highlight boxes, bordered callouts): paired by row as
 * highlight lines, as before. Real tables come from tablesFromPage.
 */
function capsBlocks(block: RawBlock, locale: Locale): LessonBlock[] {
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

  let kind: Exclude<LessonBlockKind, "table" | "image">;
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
  } else if (block.kind === "caps") kind = "highlight";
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
 * Caption for a content image, derived from the source text around it —
 * the apostilas carry no formal captions; the title is inside the
 * picture or in the sentence that points at it ("O gráfico a seguir
 * ilustra…", "Observe o quadro abaixo…"). Prefer that anchor sentence
 * from the block right before the image; otherwise the nearest
 * heading/highlight above it (the L25 diagrams sit under numbered
 * questions); otherwise a plain generic label. Never invented content.
 */
function imageCaption(neighbours: LessonBlock[], at: number): string {
  const anchor = /\b(imagem|gr[aá]fico|quadro|figura|diagrama|ilustra\w*)\b/i;
  const pointing = /\b(observe|observemos|veja|vejamos|mostrando|mostra)\b[^.!?]*\b(abaixo|a seguir|seguinte)\b/i;
  const prev = neighbours[at - 1];
  if (prev && prev.kind !== "image" && prev.kind !== "table") {
    const sentences = prev.text.match(/[^.!?…]+[.!?…:]?/g) ?? [];
    for (const sentence of sentences) {
      const clean = sentence.replace(/\s+/g, " ").trim();
      // A lowercase start is a page-break fragment, not a sentence.
      if (clean.length >= 12 && clean.length <= 200 && /^[\p{Lu}\d"“«]/u.test(clean) && (anchor.test(clean) || pointing.test(clean))) {
        return clean.replace(/:$/, ".");
      }
    }
  }
  const generic = /^(resumindo|conclus[aã]o|considere atentamente|introdu[cç][aã]o)\b/i;
  // A short standalone line right before the picture is its title in
  // the apostila ("Esquema dos seis momentos", L24).
  if (prev && prev.kind === "paragraph") {
    const title = prev.text.replace(/\s+/g, " ").trim();
    if (title.length >= 8 && title.length <= 60 && /^[\p{Lu}\d"“«]/u.test(title) && !generic.test(title) && !/[.!?…]$/.test(title)) {
      return title;
    }
  }
  for (let i = at - 1; i >= Math.max(0, at - 24); i--) {
    const block = neighbours[i];
    if (!block || block.kind === "image") continue;
    if ((block.kind === "heading" || block.kind === "subheading" || block.kind === "highlight") && block.text.trim().length >= 12 && !generic.test(block.text.trim())) {
      return block.text.trim().replace(/^\d{1,2}[.)]?\s+/, "");
    }
  }
  for (let i = at; i < Math.min(neighbours.length, at + 4); i++) {
    const block = neighbours[i];
    if (block && (block.kind === "heading" || block.kind === "subheading") && block.text.trim().length >= 12 && !generic.test(block.text.trim())) {
      return block.text.trim().replace(/^\d{1,2}[.)]?\s+/, "");
    }
  }
  return "Imagem da apostila";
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
  const extractedTables: Array<LessonBlock & { page: number; y: number }> = [];
  for (const page of pages) {
    // Vector tables first: their cell text leaves the normal flow so it
    // is never duplicated as paragraphs/highlights.
    const { tables, consumed } = tablesFromPage(page, fonts, locale);
    for (const table of tables) extractedTables.push({ ...table.block, page: page.page, y: table.y });
    // Numbered-circle markers are items of their own (11pt digits in the
    // margin); extract before line grouping or they merge into a text line
    // ("…salvar você do 03 inferno…").
    const rest: PdfPageItems = { ...page, items: [] };
    for (const item of page.items) {
      if (consumed.has(item)) continue;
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
    } else if (kind === "caps") {
      if (current && current.kind === "caps" && prev && prev.page === line.page && gap !== null && gap <= 30) current.lines.push(line);
      else {
        flush();
        current = { kind: "caps", lines: [line], marker: null };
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

  const converted: Array<LessonBlock & { page: number; y: number }> = [];
  for (const block of raw) {
    if (block.kind === "caps") {
      for (const b of capsBlocks(block, locale)) converted.push({ ...b, page: block.lines[0].page, y: block.lines[0].y });
      continue;
    }
    const convertedBlock = blockFromLines(block, locale);
    if (convertedBlock) converted.push({ ...convertedBlock, page: block.lines[0].page, y: block.lines[0].y });
  }
  // Tables join the flow in vertical page order (stable for equal y).
  converted.push(...extractedTables);
  converted.sort((a, b) => a.page - b.page || b.y - a.y);

  // Content images join at their placement: page, then vertical
  // position. The sort key is the image's bottom edge, not its top:
  // a diagram wrapped beside a paragraph (L54) starts above that
  // paragraph's first line but must read after it, and a full-width
  // image between paragraphs sits between them by either edge.
  const pageImages = pages.flatMap((page) =>
    (page.images ?? []).map((image) => ({ ...image, page: page.page })),
  );
  if (pageImages.length) {
    const withImages: Array<LessonBlock & { page: number; y: number }> = [...converted];
    for (const placed of pageImages) {
      const image: LessonImage = {
        url: placed.url,
        width: placed.width,
        height: placed.height,
        alt: "",
      };
      const block: LessonBlock & { page: number; y: number } = {
        kind: "image",
        text: "",
        spans: [],
        refs: [],
        image,
        page: placed.page,
        y: placed.y0,
      };
      let at = withImages.findIndex(
        (other) => other.page > placed.page || (other.page === placed.page && other.y < placed.y0),
      );
      if (at < 0) at = withImages.length;
      const caption = imageCaption(withImages, at);
      image.caption = caption;
      image.alt = caption;
      block.text = imageBlockText(image);
      block.spans = [{ text: block.text }];
      withImages.splice(at, 0, block);
    }
    converted.length = 0;
    converted.push(...withImages);
  }

  // A paragraph/quote split by a page break is one block in the apostila.
  const merged: Array<LessonBlock & { page: number; y: number }> = [];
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

  return merged.flatMap(({ page: _page, y: _y, ...block }) => splitLongBlock(block, locale));
}
