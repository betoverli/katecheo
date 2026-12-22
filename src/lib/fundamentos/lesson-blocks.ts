/**
 * Native lesson reading, formatted: turn the reconstructed apostila paragraphs
 * (lesson-content.ts) into reader blocks — headings, subheadings, scripture
 * quotes, highlight lines and readable paragraphs — with Bible references
 * located inside each block so the app can render them as note pills.
 *
 * Why heuristics: the PDF ingest kept plain text only. Font weight, italics,
 * colour and layout (the apostila's own formatting) were lost at extraction
 * (chunk.ts), so structure is recovered from the text itself: ALL-CAPS section
 * titles, numbered subheadings ("1) …", "01 …:"), scripture quotes that end
 * in a reference, superscript verse numbers, and the intro/footer boilerplate
 * every apostila carries. This runs AFTER translation on the final text, so
 * the translation cache (keyed by the original paragraph segments) is
 * untouched; the patterns cover pt/en/es.
 *
 * Known limits: a quote with no trailing reference and no verse numbers reads
 * as a normal paragraph; displaced list numbers from two-column PDF layouts
 * ("… pas- 01 sada …") stay inline; emphasis that was only typographic in
 * the PDF cannot be recovered.
 */

import type { Locale } from "../bible/books";
import { findAnswerBibleRefs, type AnswerBibleRef } from "./refs";

export type LessonBlockKind = "heading" | "subheading" | "paragraph" | "quote" | "highlight" | "table" | "image";

/** One cell of a vector table from the source PDF (filled-rectangle grid). */
export type LessonTableCell = {
  text: string;
  /** Inline strong/emphasis spans from the PDF; joins to `text`. */
  spans?: LessonSpan[];
  /** Bible references inside the cell text (UTF-16 offsets), for pills. */
  refs: AnswerBibleRef[];
};

/**
 * A table whose cells are filled rectangles in the apostila PDF (green
 * header, grey body — no ruling lines). `header` marks the first row as a
 * header (green/caps in the source). A row with a single cell in a
 * multi-column table is a merged title row spanning the full width.
 */
export type LessonTable = {
  header: boolean;
  rows: LessonTableCell[][];
};

/**
 * Plain-text form of a table: paired lines "cell — cell", one per row.
 * Always stored as the block's `text` so older app builds (which do not
 * know kind "table") degrade to readable lines instead of crashing or
 * dropping the content.
 */
/**
 * A content image from the apostila PDF (diagram, rasterised table or
 * illustration), re-encoded to WebP and hosted on Vercel Blob. `width`/
 * `height` are the encoded pixel dimensions, so the reader can reserve
 * the exact aspect ratio before the bytes arrive. The PDF has no formal
 * captions: `caption` is derived from the anchor sentence/title next to
 * the image in the source, and `alt` carries the same text for
 * accessibility. Diagram-internal text stays Portuguese in every locale;
 * translated captions say so (translate-blocks.ts).
 */
export type LessonImage = {
  url: string;
  width: number;
  height: number;
  caption?: string;
  alt: string;
};

/**
 * Plain-text form of an image block: its caption/alt. Always stored as
 * the block's `text` so older app builds (which do not know kind
 * "image") degrade to that line instead of crashing or leaving a hole
 * where the teaching pointed at a picture.
 */
export function imageBlockText(image: LessonImage): string {
  return (image.caption ?? image.alt).trim();
}

export function tableBlockText(rows: LessonTableCell[][]): string {
  return rows
    .map((row) => row.map((cell) => cell.text.trim()).filter(Boolean).join(" — "))
    .filter(Boolean)
    .join("\n");
}

/** Inline typography from the source PDF, in reading order; joins to `text`. */
export type LessonSpan = {
  text: string;
  marks?: Array<"strong" | "emphasis">;
};

export type LessonBlock = {
  kind: LessonBlockKind;
  text: string;
  /** Bible references inside `text` (UTF-16 offsets), for note-style pills. */
  refs: AnswerBibleRef[];
  /** Inline strong/emphasis spans from the PDF (absent in legacy blocks). */
  spans?: LessonSpan[];
  /** Numbered-circle list marker from the PDF ("01".."07"), when present. */
  marker?: string;
  /** Table structure when kind is "table"; refs then live in the cells. */
  table?: LessonTable;
  /** Hosted image when kind is "image"; `text` is its caption/alt. */
  image?: LessonImage;
};

export type LessonBlockInput = { text: string; heading?: boolean };

const INTRO_WORD = /^(introdu[cç][aã]o|introduction|introducci[oó]n)\b/i;
const TITLE_LINE = /^(li[cç][aã]o|lesson|lecci[oó]n)\s+\d+(\.\d+)?\b/i;
const FOOTER = /fundamentos\.me|contato@fundamentos/i;
const SUPERSCRIPT_VERSE = /[¹²³⁴⁵⁶⁷⁸⁹⁰]/;

/** Drop apostila boilerplate: cover title line, intro header, back-page footer. */
function cleanParagraph(raw: string, author: string | null, isFirst: boolean): string | null {
  let text = raw.replace(/\s+/g, " ").trim();
  if (!text) return null;
  if (FOOTER.test(text) && text.length <= 320) return null;
  if (isFirst && TITLE_LINE.test(text) && text.length <= 120) return null;
  if (INTRO_WORD.test(text)) {
    // "Introdução <título> Por <autor> <corpo…>" — the reader header already
    // shows title and teacher, so cut through the author name when present.
    if (author) {
      const at = text.toLowerCase().indexOf(author.toLowerCase());
      if (at > 0 && at < 200) {
        text = text.slice(at + author.length).trim();
        return text || null;
      }
    }
    // No author to anchor on: drop the intro word + title up to the first
    // sentence-like restart only when the paragraph is just the header.
    if (text.length <= 140) return null;
  }
  return text;
}

function isCapsWord(word: string): boolean {
  const letters = word.replace(/[^\p{L}]/gu, "");
  return letters.length >= 2 && letters === letters.toUpperCase() && letters !== letters.toLowerCase();
}

/**
 * ALL-CAPS section title at the start of `text` ("CONCLUSÃO Nesta…",
 * "UMA ORDEM Essa…", "PRIMEIRA AFIRMAÇÃO A ressurreição…"). Returns the
 * heading and the rest, or null. A single caps word needs ≥4 letters so
 * acronyms opening a sentence do not become headings.
 */
function splitCapsHeading(text: string): { heading: string; rest: string } | null {
  const words = text.split(" ");
  let n = 0;
  while (n < words.length && n < 6 && isCapsWord(words[n])) n++;
  if (n === 0 || n === words.length) return null;
  if (n === 1 && words[0].replace(/[^\p{L}]/gu, "").length < 4) return null;
  const rest = words.slice(n).join(" ");
  // The body after a heading restarts as a sentence (capital) or continues
  // lowercase after a colon-style title; a lowercase connector means the caps
  // word was mid-sentence emphasis, not a heading.
  if (!/^[\p{Lu}\d"“«(]/u.test(rest)) return null;
  return { heading: words.slice(0, n).join(" ").replace(/:$/, ""), rest };
}

/**
 * Numbered subheading at the start of `text`: "01 Amplitude do conselho de
 * Deus: …", "1) O conselho de Deus O que você…", "4) Campo de batalha na
 * mente: uma advertência Quantos…". The heading ends at its colon, or where
 * the body restarts with a capitalised word after lowercase heading words.
 */
function splitNumberedHeading(text: string): { heading: string; rest: string } | null {
  const m = text.match(/^(\d{1,2})([.)])\s+(.+)$/);
  if (!m) return null;
  const label = `${m[1]}${m[2]}`;
  const body = m[3];
  const colon = body.indexOf(":");
  if (colon > 0 && colon <= 70) {
    // "01 Título: corpo" — but "4) Título: subtítulo Corpo" keeps the
    // lowercase subtitle inside the heading.
    const after = body.slice(colon + 1).trim();
    const subtitle = after.match(/^([\p{Ll}][^.!?]{0,50}?)\s+(?=[\p{Lu}])/u);
    if (m[2] === ")" && subtitle && subtitle[1].split(" ").length <= 5) {
      return {
        heading: `${label} ${body.slice(0, colon + 1)} ${subtitle[1]}`,
        rest: after.slice(subtitle[1].length).trim(),
      };
    }
    return { heading: `${label} ${body.slice(0, colon)}`, rest: after };
  }
  if (m[2] !== ")") return null;
  const words = body.split(" ");
  // Heading words: first word capitalised, then lowercase/connector words,
  // until the body restarts capitalised (question or new sentence).
  let n = 1;
  while (n < words.length && n < 13) {
    const w = words[n];
    const afterConnector = /^(de|da|do|das|dos|a|o|as|os|um|uma|e|of|the|y|en|la|el|los|las)$/i.test(words[n - 1]);
    if (/^[¿¡]?[\p{Lu}]/u.test(w) && n >= 2 && !afterConnector) break;
    if (/[.!?]$/.test(w)) return null;
    n++;
  }
  if (n < 2 || n >= words.length) return null;
  return { heading: `${label} ${words.slice(0, n).join(" ")}`, rest: words.slice(n).join(" ") };
}

/**
 * Caps highlight list: "1 TRÊS ANOS CONTINUIDADE 2 NOITE E DIA INTENSIDADE …"
 * (a table in the PDF). Returns one line per numbered item.
 */
function splitHighlightList(text: string): { lines: string[]; rest: string } | null {
  if (!/^1\s+[\p{Lu}]/u.test(text)) return null;
  const lines: string[] = [];
  let rest = text;
  for (let expected = 1; expected <= 12; expected++) {
    const m = rest.match(new RegExp(`^${expected}\\s+([\\s\\S]+)$`));
    if (!m) break;
    const words = m[1].split(" ");
    let n = 0;
    while (n < words.length && (isCapsWord(words[n]) || /^[EAOY]$/.test(words[n]))) n++;
    if (n === 0) return null;
    // A trailing single-letter "caps" word is the article opening the body.
    if (n > 1 && /^[EAOY]$/.test(words[n - 1]) && /^\p{Ll}/u.test(words[n] ?? "")) n--;
    lines.push(`${expected}. ${words.slice(0, n).join(" ")}`);
    rest = words.slice(n).join(" ");
    // Next item must follow immediately; anything else is the body resuming.
    if (!new RegExp(`^${expected + 1}\\s+[\\p{Lu}]`, "u").test(rest)) break;
  }
  if (lines.length < 3) return null;
  return { lines, rest };
}

/** Sentence spans (start offsets) of `text`, naive but stable for pt/en/es prose. */
function sentenceStarts(text: string): number[] {
  const starts = [0];
  const re = /[.!?…]["”»']?\s+(?=[\p{Lu}\d"“«(])/gu;
  let m: RegExpExecArray | null;
  while ((m = re.exec(text))) starts.push(m.index + m[0].length);
  return starts;
}

/**
 * Scripture quote inside `text`: a run of sentences ending in a Bible
 * reference that stands as its citation ("… Amém. Mt 28:18-20 O Senhor…"),
 * or a run carrying superscript verse numbers. Returns the quote span.
 */
function findQuote(
  text: string,
  locale: Locale,
): { start: number; end: number } | null {
  const refs = findAnswerBibleRefs(text, locale);
  for (const ref of refs) {
    let refEnd = ref.start + ref.length;
    const commaVerses = text.slice(refEnd).match(/^,\s*\d+(?:\s*[-–]\s*\d+)?/);
    if (commaVerses) refEnd += commaVerses[0].length;
    const after = text.slice(refEnd);
    // Citation position: reference closes the quote, teaching resumes after.
    if (!/^\s+[\p{Lu}\d]/u.test(after) && after.trim() !== "") continue;
    const before = text.slice(0, ref.start).trimEnd();
    if (!/[.!?…]["”»']?$/.test(before) && !SUPERSCRIPT_VERSE.test(before)) continue;

    const starts = sentenceStarts(text.slice(0, ref.start));
    // Walk back over the quoted sentences: stop at an intro sentence that
    // names the book/chapter or ends with a colon ("O Salmo 139 mostra…",
    // "dizendo: …"), and cap the quote at ~4 sentences / 700 chars.
    let start = starts[starts.length - 1] ?? 0;
    for (let i = starts.length - 1; i >= 0; i--) {
      const s = starts[i];
      const sentence = text.slice(s, starts[i + 1] ?? ref.start);
      if (i < starts.length - 1 && i > 0) {
        const introLike =
          /:\s*$/.test(sentence.trim()) ||
          new RegExp(`\\b${ref.text.split(/\s+/)[0]}\\b`, "i").test(sentence) ||
          /\b(salmo|psalm|texto|passagem|escrito|diz|dizendo|says|written)\b/i.test(sentence);
        if (introLike) break;
        if (ref.start - s > 700 || starts.length - 1 - i >= 3) break;
      }
      start = s;
      if (s === 0) break;
    }
    // A quote that is the whole paragraph start is the common apostila shape;
    // a mid-paragraph quote needs verse numbers, an "Amém/Amen" close, or an
    // intro sentence right before it, so teaching prose is not mislabelled.
    if (start > 0) {
      const quoteText = text.slice(start, ref.start);
      const prevSentence = text.slice(starts[starts.indexOf(start) - 1] ?? 0, start);
      const strong =
        SUPERSCRIPT_VERSE.test(quoteText) ||
        /\b(amém|amen|amén)\.?\s*$/i.test(quoteText.trim()) ||
        /:\s*$/.test(prevSentence.trim()) ||
        /\b(salmo|psalm)\s+\d+/i.test(prevSentence);
      if (!strong) continue;
    }
    if (refEnd - start < 40) continue;
    return { start, end: refEnd };
  }
  return null;
}

/** Split a long teaching paragraph into readable 2–3 sentence paragraphs. */
function splitReadable(text: string): string[] {
  if (text.length <= 520) return [text];
  const starts = sentenceStarts(text);
  const out: string[] = [];
  let from = 0;
  for (let i = 1; i < starts.length; i++) {
    if (starts[i] - from >= 380) {
      out.push(text.slice(from, starts[i]).trim());
      from = starts[i];
    }
  }
  const tail = text.slice(from).trim();
  if (tail) {
    if (out.length && tail.length < 160 && !tail.endsWith(":")) out[out.length - 1] += ` ${tail}`;
    else out.push(tail);
  }
  return out.filter(Boolean);
}

function pushBlock(out: LessonBlock[], kind: LessonBlockKind, text: string, locale: Locale) {
  const clean = text.replace(/\s+/g, " ").trim();
  if (!clean) return;
  out.push({ kind, text: clean, refs: findAnswerBibleRefs(clean, locale) });
}

/** One reconstructed paragraph → formatted blocks (recursive on the remainder). */
function blocksFromText(text: string, locale: Locale, out: LessonBlock[], depth = 0) {
  const clean = text.trim();
  if (!clean || depth > 24) {
    if (clean) pushBlock(out, "paragraph", clean, locale);
    return;
  }

  const colonList = clean.match(/^([\s\S]+?:)\s+(1\s+[\p{Lu}][\s\S]+)$/u);
  if (colonList && splitHighlightList(colonList[2])) {
    blocksFromText(colonList[1], locale, out, depth + 1);
    blocksFromText(colonList[2], locale, out, depth + 1);
    return;
  }
  const highlights = splitHighlightList(clean);
  if (highlights) {
    for (const line of highlights.lines) pushBlock(out, "highlight", line, locale);
    if (highlights.rest) blocksFromText(highlights.rest, locale, out, depth + 1);
    return;
  }

  const numbered = splitNumberedHeading(clean);
  if (numbered) {
    pushBlock(out, "subheading", numbered.heading, locale);
    blocksFromText(numbered.rest, locale, out, depth + 1);
    return;
  }

  const caps = splitCapsHeading(clean);
  if (caps) {
    pushBlock(out, "heading", caps.heading, locale);
    blocksFromText(caps.rest, locale, out, depth + 1);
    return;
  }

  const quote = findQuote(clean, locale);
  if (quote) {
    if (quote.start > 0) blocksFromText(clean.slice(0, quote.start), locale, out, depth + 1);
    pushBlock(out, "quote", clean.slice(quote.start, quote.end), locale);
    const rest = clean.slice(quote.end).trim();
    if (rest) blocksFromText(rest, locale, out, depth + 1);
    return;
  }

  // A caps/numbered heading can also sit mid-paragraph after a sentence
  // ("… ordem clara. UMA ORDEM Essa ordem…", "… areia. 1) O conselho…").
  const mid = clean.match(/^(.+?[.!?…])\s+((?:\d{1,2}[.)]\s+|[\p{Lu}]{3,}(?:\s+[\p{Lu}]{2,}){0,5}\s+)[\s\S]+)$/u);
  if (mid && (splitNumberedHeading(mid[2]) || splitCapsHeading(mid[2]))) {
    blocksFromText(mid[1], locale, out, depth + 1);
    blocksFromText(mid[2], locale, out, depth + 1);
    return;
  }

  for (const part of splitReadable(clean)) pushBlock(out, "paragraph", part, locale);
}

export function blocksFromParagraphs(
  paragraphs: LessonBlockInput[],
  locale: Locale,
  opts: { author?: string | null } = {},
): LessonBlock[] {
  const out: LessonBlock[] = [];
  paragraphs.forEach((paragraph, i) => {
    const text = cleanParagraph(paragraph.text, opts.author ?? null, i === 0);
    if (!text) return;
    if (paragraph.heading) {
      pushBlock(out, "heading", text, locale);
      return;
    }
    blocksFromText(text, locale, out);
  });
  return out;
}
