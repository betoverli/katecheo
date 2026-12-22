import { BOOKS, type Locale } from "../bible/books";

/** A Bible reference found in text; offsets are UTF-16 code units (same as NSString). */
export type AnswerBibleRef = {
  start: number;
  length: number;
  text: string;
  bookId: string;
  chapter: number;
  verseStart: number | null;
  verseEnd: number | null;
};

/**
 * Reference scanner for lesson/answer text (pt/en/es).
 *
 * The apostilas write references in every shape Brazilian preaching uses:
 * full names and abbreviations, spaced numbered abbreviations ("1 Tm 5:17",
 * "1 Co 8:3"), dotted verses ("Ef 4.11-16"), comma verse lists
 * ("Hb 3:12,13", "At 20:20, 27, 31"), chapter lists ("Mt 5,6 e 7"),
 * semicolon chapter lists ("Rm 8:1; 12:2"), cross-chapter ranges, and the
 * spelled-out forms ("Efésios capítulo 4", "versículo 16 de Efésios
 * capítulo 4", "Ephesians chapter 4, verse 16"). The previous scanner
 * (shared Bible parser + chapter-only names) missed all of those except
 * the plain "Book C:V" shape — in L2 alone 11 of 33 references had no pill.
 *
 * Every list item becomes its own pill ("Hb 3:12" + "13"), so each pill
 * opens exactly the passage it labels. Chapter/verse bounds are validated
 * against the book catalog, which keeps lesson numbers, dates and
 * "QUADRO 1" out. Abbreviations match case-sensitively ("Is" is Isaías,
 * "is" is English); full names match case-insensitively ("GENESIS 1" in a
 * timeline graphic). Alias collisions resolve in the reader's locale first
 * ("Jn" is Juan in es, Jonas in pt).
 */

type AliasEntry = { id: string; kind: "name" | "abbr"; alias: string };

function buildAliases(locale: Locale): Map<string, AliasEntry> {
  const map = new Map<string, AliasEntry>();
  const add = (alias: string, id: string, kind: AliasEntry["kind"]) => {
    if (!alias || alias.length < 2) return;
    const key = kind === "name" ? alias.toLowerCase() : alias;
    if (!map.has(key)) map.set(key, { id, kind, alias });
  };
  const order: Locale[] = [locale, ...(["pt", "en", "es"] as Locale[]).filter((l) => l !== locale)];
  for (const loc of order) {
    for (const book of BOOKS) {
      add(book.names[loc], book.id, "name");
      add(book.abbr[loc], book.id, "abbr");
      // Spaced numbered abbreviation: 1Tm -> "1 Tm", 1Cor -> "1 Cor".
      const abbr = book.abbr[loc].match(/^([123])([A-Za-zÀ-ÿ].*)$/);
      if (abbr) add(`${abbr[1]} ${abbr[2]}`, book.id, "abbr");
      // Roman-numeral name: 1 João -> I João.
      const name = book.names[loc].match(/^([123])\s+(.+)$/);
      if (name) add(`${"I".repeat(Number(name[1]))} ${name[2]}`, book.id, "name");
    }
  }
  add("Salmo", "PSA", "name");
  add("Psalm", "PSA", "name");
  add("Cantares", "SNG", "name");
  add("Cânticos", "SNG", "name");
  add("Gêneses", "GEN", "name"); // timeline graphics pluralise it ("GÊNESES 1")
  add("Atos dos Apóstolos", "ACT", "name");
  add("Hechos de los Apóstoles", "ACT", "name");
  return map;
}

const ALIAS_MAPS: Record<Locale, Map<string, AliasEntry>> = {
  pt: buildAliases("pt"),
  en: buildAliases("en"),
  es: buildAliases("es"),
};

function escapeRe(value: string) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

const ALL_ALIASES = [...ALIAS_MAPS.pt.values()].sort((a, b) => b.alias.length - a.alias.length);
const NAME_PATTERN = ALL_ALIASES.filter((a) => a.kind === "name").map((a) => escapeRe(a.alias)).join("|");
const ABBR_PATTERN = ALL_ALIASES.filter((a) => a.kind === "abbr").map((a) => escapeRe(a.alias)).join("|");

// Groups: 2,3,4 = "capítulo C, versículo V-V" form; 5,6,7,8 = "C:V-V" form
// (7 = cross-chapter end chapter); the list tail is appended as group 9.
const TAIL = String.raw`(?:\s+(?:cap[ií]tulo|chapter)\s+(\d{1,3})(?:\s*[,;]?\s*(?:vers[ií]culos?|verses?|v{1,2}\.?)\s*(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?)?|\s+(\d{1,3})(?:\s*[:.]\s*(\d{1,3})(?:\s*[-–]\s*(?:(\d{1,3})\s*[:.]\s*)?(\d{1,3}))?)?)`;
const LIST = String.raw`((?:\s*,\s*\d{1,3}(?:\s*[-–]\s*\d{1,3})?)+(?:\s+(?:e|and|y)\s+\d{1,3})?|\s*;\s*\d{1,3}\s*[:.]\s*\d{1,3}(?:\s*[-–]\s*\d{1,3})?(?:\s*,\s*\d{1,3}(?:\s*[-–]\s*\d{1,3})?)*)?`;

const NAME_RE = new RegExp(String.raw`(?<![\p{L}\p{N}])(${NAME_PATTERN})${TAIL}${LIST}`, "giu");
const ABBR_RE = new RegExp(String.raw`(?<![\p{L}\p{N}])(${ABBR_PATTERN})\.?${TAIL}${LIST}`, "gu");
const VERSE_OF_RE = new RegExp(
  String.raw`(?<![\p{L}\p{N}])(?:vers[ií]culo|verse)\s+(\d{1,3})\s+(?:de|of|del|do|da)\s+(${NAME_PATTERN})\s+(?:cap[ií]tulo|chapter)\s+(\d{1,3})`,
  "giu",
);

function isValid(bookId: string, chapter: number, verse: number | null): boolean {
  const book = BOOKS.find((b) => b.id === bookId);
  if (!book) return false;
  if (chapter < 1 || chapter > book.verses.length) return false;
  // +2 slack: a few apostila citations run a verse past the catalog count
  // (translation differences); the pill still opens the right chapter.
  if (verse !== null && (verse < 1 || verse > (book.verses[chapter - 1] ?? 0) + 2)) return false;
  return true;
}

/** Scan text for Bible references in every shape the apostilas use. */
export function findAnswerBibleRefs(text: string, locale: Locale): AnswerBibleRef[] {
  const aliasMap = ALIAS_MAPS[locale] ?? ALIAS_MAPS.pt;
  const out: AnswerBibleRef[] = [];
  const seen: Array<[number, number]> = [];
  const overlaps = (s: number, e: number) => seen.some(([a, b]) => s < b && e > a);
  const push = (start: number, length: number, bookId: string, chapter: number, verseStart: number | null, verseEnd: number | null) => {
    if (length <= 0 || overlaps(start, start + length)) return;
    if (!isValid(bookId, chapter, verseStart)) return;
    seen.push([start, start + length]);
    out.push({ start, length, text: text.slice(start, start + length), bookId, chapter, verseStart, verseEnd });
  };

  // "versículo 16 de Efésios capítulo 4" first, so the shorter
  // "Efésios capítulo 4" inside it does not win the overlap.
  const verseOf = new RegExp(VERSE_OF_RE.source, VERSE_OF_RE.flags);
  let m: RegExpExecArray | null;
  while ((m = verseOf.exec(text))) {
    const entry = aliasMap.get(m[2].toLowerCase());
    if (entry) push(m.index, m[0].length, entry.id, Number(m[3]), Number(m[1]), Number(m[1]));
  }

  const patterns: Array<{ re: RegExp; kind: AliasEntry["kind"] }> = [
    { re: new RegExp(NAME_RE.source, NAME_RE.flags), kind: "name" },
    { re: new RegExp(ABBR_RE.source, ABBR_RE.flags), kind: "abbr" },
  ];
  for (const { re, kind } of patterns) {
    while ((m = re.exec(text))) {
      const entry = aliasMap.get(kind === "name" ? m[1].toLowerCase() : m[1]);
      if (!entry) continue;
      const bookId = entry.id;
      const chapter = Number(m[2] ?? m[5]);
      const verseStart = m[3] ?? m[6] ? Number(m[3] ?? m[6]) : null;
      let verseEnd = m[4] ?? m[8] ? Number(m[4] ?? m[8]) : verseStart;
      const crossChapter = m[7] ? Number(m[7]) : null;
      if (verseStart === null && kind === "abbr" && !m[9]) {
        // Chapter-only abbreviation ("Ef 4") only where a reference list or
        // parenthesis makes it unambiguous; bare "At 3" in prose is noise.
        const before = text.slice(Math.max(0, m.index - 3), m.index);
        if (!/(^|[(\|;]\s*)$/.test(before)) continue;
      }
      if (crossChapter && crossChapter !== chapter) {
        verseEnd = BOOKS.find((b) => b.id === bookId)?.verses[chapter - 1] ?? verseEnd;
      }
      if (verseStart !== null && verseEnd !== null && verseEnd < verseStart) verseEnd = verseStart;
      const mainLength = m[0].length - (m[9] ? m[9].length : 0);
      push(m.index, mainLength, bookId, chapter, verseStart, verseEnd);

      if (!m[9]) continue;
      const tailStart = m.index + mainLength;
      const tail = m[9];
      const itemRe = /([,;])\s*(?:(\d{1,3})\s*[:.]\s*)?(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?/g;
      let item: RegExpExecArray | null;
      while ((item = itemRe.exec(tail))) {
        let itemChapter = chapter;
        let itemStart: number | null;
        let itemEnd: number | null;
        if (item[1] === ";" && item[2]) {
          itemChapter = Number(item[2]);
          itemStart = Number(item[3]);
          itemEnd = item[4] ? Number(item[4]) : itemStart;
        } else if (verseStart === null) {
          itemChapter = Number(item[3]);
          itemStart = null;
          itemEnd = null;
        } else {
          itemStart = Number(item[3]);
          itemEnd = item[4] ? Number(item[4]) : itemStart;
        }
        const start = tailStart + item.index + (item[2] ? item[0].indexOf(item[2]) : item[0].indexOf(item[3]));
        push(start, tailStart + item.index + item[0].length - start, bookId, itemChapter, itemStart, itemEnd);
      }
      // Chapter-list tail: "Mt 5,6 e 7".
      const andRe = /\s+(?:e|and|y)\s+(\d{1,3})/g;
      while ((item = andRe.exec(tail))) {
        if (verseStart !== null) continue;
        const start = tailStart + item.index + item[0].indexOf(item[1]);
        push(start, item[1].length, bookId, Number(item[1]), null, null);
      }
    }
  }
  return out.sort((a, b) => a.start - b.start);
}
