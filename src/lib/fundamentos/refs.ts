import { BOOKS, type Locale } from "@/lib/bible/books";
import { parseReference, scanReferences } from "@/lib/bible/parse";

/** A Bible reference found in an answer; offsets are UTF-16 code units (same as NSString). */
export type AnswerBibleRef = {
  start: number;
  length: number;
  text: string;
  bookId: string;
  chapter: number;
  verseStart: number | null;
  verseEnd: number | null;
};

function escapeRe(value: string) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

// Full book names only (no abbreviations) so "Ex 2" / "At 3" style noise is not linked.
const FULL_NAMES = [...new Set(BOOKS.flatMap((b) => [b.names.pt, b.names.en, b.names.es]))]
  .filter((n) => n.length >= 3)
  .sort((a, b) => b.length - a.length)
  .map(escapeRe)
  .join("|");

const CHAPTER_ONLY_RE = new RegExp(
  `(?<![\\p{L}\\p{N}])((?:[123]|I{1,3})\\s+)?(${FULL_NAMES})\\s+(\\d{1,3})(?![\\p{N}]|\\s*[:.]\\s*\\d|,\\d)`,
  "gu",
);

/** Scan an answer for verse refs (existing scanner) plus chapter-only refs ("Mateus 24"). */
export function findAnswerBibleRefs(text: string, locale: Locale): AnswerBibleRef[] {
  const out: AnswerBibleRef[] = [];
  const seen: Array<[number, number]> = [];
  const overlaps = (s: number, e: number) => seen.some(([a, b]) => s < b && e > a);
  const locales: Locale[] = [locale, ...(["pt", "en", "es"] as Locale[]).filter((l) => l !== locale)];
  for (const loc of locales) {
    for (const hit of scanReferences(text, loc)) {
      const end = hit.index + hit.length;
      if (overlaps(hit.index, end)) continue;
      seen.push([hit.index, end]);
      out.push({
        start: hit.index,
        length: hit.length,
        text: hit.raw,
        bookId: hit.passage.bookId,
        chapter: hit.passage.chapter,
        verseStart: hit.passage.verseStart,
        verseEnd: hit.passage.verseEnd,
      });
    }
  }
  const re = new RegExp(CHAPTER_ONLY_RE.source, CHAPTER_ONLY_RE.flags);
  let m: RegExpExecArray | null;
  while ((m = re.exec(text))) {
    const raw = m[0];
    const end = m.index + raw.length;
    if (overlaps(m.index, end)) continue;
    const passage = parseReference(raw, locale) || parseReference(raw, "pt") || parseReference(raw, "en") || parseReference(raw, "es");
    if (!passage || passage.verseStart !== null) continue;
    const book = BOOKS.find((b) => b.id === passage.bookId);
    if (!book || passage.chapter < 1 || passage.chapter > book.verses.length) continue;
    seen.push([m.index, end]);
    out.push({ start: m.index, length: raw.length, text: raw, bookId: passage.bookId, chapter: passage.chapter, verseStart: null, verseEnd: null });
  }
  // Singular "Salmo 23" / "Salmo 4:3" (very common in pt/es) is not a catalog alias.
  const psalm = /(?<![\p{L}\p{N}])Salmo\s+(\d{1,3})(?:\s*[:.]\s*(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?)?(?![\p{N}])/gu;
  while ((m = psalm.exec(text))) {
    const end = m.index + m[0].length;
    const chapter = Number(m[1]);
    if (overlaps(m.index, end) || chapter < 1 || chapter > 150) continue;
    seen.push([m.index, end]);
    out.push({
      start: m.index,
      length: m[0].length,
      text: m[0],
      bookId: "PSA",
      chapter,
      verseStart: m[2] ? Number(m[2]) : null,
      verseEnd: m[3] ? Number(m[3]) : null,
    });
  }
  return out.sort((a, b) => a.start - b.start);
}
