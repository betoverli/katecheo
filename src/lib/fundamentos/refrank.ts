/** Pure ranking of the Bible refs found in cited excerpts by relevance to an answer (unit-tested). */
export type RefHitText = { start: number; length: number; text: string; bookId: string; chapter: number; verseStart: number | null; verseEnd: number | null };

const REF_STOP = new Set(
  "para como pelo pela pelos pelas esse essa esses essas isso aquele aquela entre sobre desde quando porque ainda mesmo muito muitos todos todas outro outra outros outras seus suas ao aos uma uns umas dele dela deles delas cada onde qual quais tambem também apenas pois sendo estar estão serem ficar ser foi são nao não que com por mais mas dos das nos nas the and that this with from have for are was not you your what which their them they will has been were than then into onto also only each other more some such para como con por los las una unos unas del que pero muy entre sobre desde cuando donde cual cuales también solo".split(/\s+/),
);

function contentWords(text: string): Set<string> {
  const out = new Set<string>();
  for (const w of text.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").split(/[^a-z0-9]+/)) {
    if (w.length >= 5 && !REF_STOP.has(w)) out.add(w.slice(0, 7));
  }
  return out;
}

export type RankedSourceRef = { bookId: string; chapter: number; verseStart: number | null; verseEnd: number | null; text: string; marker: number; score: number };

/**
 * Which Bible texts best support THIS answer? The refs of the cited excerpts are ranked by how
 * much the verse text quoted right next to the ref (the material transcribes the passage before
 * naming it) overlaps with the answer's own words. A ref that only appears in passing (a list of
 * sins, another subject) scores low; the passage the argument is built on scores high. Always
 * returns refs the material itself contains.
 */
export function rankSourceRefs(
  chunks: Array<{ body: string; marker: number; hits: RefHitText[] }>,
  answerText: string,
  max = 3,
  /** Portuguese search queries (question, standalone, synonym variants): they keep the ranking meaningful when the answer is in en/es. */
  queryTexts: string[] = [],
): RankedSourceRef[] {
  const answerWords = contentWords(`${answerText.replace(/\[\d+(?:,\s*\d+)*\]/g, " ")} ${queryTexts.join(" ")}`);
  type Cand = { hit: RefHitText; marker: number; words: Set<string> };
  const cands: Cand[] = [];
  for (const c of chunks) {
    const hits = [...c.hits].sort((a, b) => a.start - b.start);
    const verseHits = hits.filter((h) => h.verseStart !== null);
    for (const h of verseHits.length ? verseHits : hits) {
      // The passage quoted for this ref sits between the previous ref and this one.
      const before = hits.filter((x) => x.start + x.length <= h.start).pop();
      const next = hits.find((x) => x.start >= h.start + h.length);
      const from = Math.max(before ? before.start + before.length : 0, h.start - 600);
      const to = Math.min(next ? next.start : c.body.length, h.start + h.length);
      cands.push({ hit: h, marker: c.marker, words: contentWords(c.body.slice(from, to)) });
    }
  }
  // Words that occur in every quoted passage (casamento, mulher…) say little; rare shared words say a lot.
  const df = new Map<string, number>();
  for (const c of cands) for (const w of c.words) df.set(w, (df.get(w) ?? 0) + 1);
  const best = new Map<string, RankedSourceRef>();
  for (const c of cands) {
    let score = 0;
    let shared = 0;
    for (const w of c.words) {
      if (!answerWords.has(w)) continue;
      shared += 1;
      score += Math.log(1 + cands.length / (df.get(w) ?? 1));
    }
    const h = c.hit;
    const key = `${h.bookId}|${h.chapter}|${h.verseStart ?? ""}|${h.verseEnd ?? ""}`;
    const seen = best.get(key);
    if (shared >= 2 && (!seen || score > seen.score)) {
      best.set(key, { bookId: h.bookId, chapter: h.chapter, verseStart: h.verseStart, verseEnd: h.verseEnd, text: h.text, marker: c.marker, score });
    }
  }
  return [...best.values()].sort((a, b) => b.score - a.score).slice(0, max);
}

/**
 * Brazilian lesson material writes verses with a dot ("Mateus 19.9", "Lucas 16.18", "Romanos 7.1-3"),
 * which the Bible scanner (colon notation) does not see. Rewrite "<word> 19.9" as "<word> 19:9" —
 * same length, so every offset in the text stays valid — before scanning for references.
 */
export function dotRefsToColon(text: string): string {
  return text.replace(/(?<=\p{L}\s)(\d{1,3})\.(\d{1,3}(?:\s*[-–]\s*\d{1,3})?)(?![\p{N}])/gu, "$1:$2");
}
