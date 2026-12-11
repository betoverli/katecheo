/**
 * Retrieval grouping (one unit = one lesson) and post-answer grounding checks. Pure, unit-tested.
 */

export type SourceKind = "pdf" | "edited" | "live";

export type RetrievedChunk = {
  chunkId: number;
  sourceId: string;
  lessonKey: string;
  kind: SourceKind;
  body: string;
  page: number | null;
  tStart: number | null;
  /** Position of the chunk inside its source (reading order). */
  ord?: number;
  /** Fused rank score (higher = better). */
  score: number;
  /** Cosine similarity when vector search ran (0..1), else null. */
  similarity: number | null;
  /** Best full-text hit of one of the search queries: kept even when its lesson's source is already represented. */
  lexicalTop?: boolean;
};

export type LessonGroup = { lessonKey: string; best: number; chunks: RetrievedChunk[] };

/** Reciprocal-rank fusion of several ranked lists of chunk ids. */
export function rrfFuse(lists: number[][], k = 60): Map<number, number> {
  const scores = new Map<number, number>();
  for (const list of lists) {
    list.forEach((id, rank) => scores.set(id, (scores.get(id) ?? 0) + 1 / (k + rank + 1)));
  }
  return scores;
}

/**
 * Group ranked chunks by lesson and diversify inside each lesson: edited video and live repeat
 * much of the same teaching, so a lesson contributes at most one chunk per source kind first,
 * then extra chunks only from kinds not yet used — the live's Q&A part can still surface.
 */
export function groupByLesson(
  chunks: RetrievedChunk[],
  opts: { maxLessons?: number; maxPerLesson?: number; maxTotal?: number } = {},
): LessonGroup[] {
  const maxLessons = opts.maxLessons ?? 4;
  const maxPerLesson = opts.maxPerLesson ?? 3;
  const maxTotal = opts.maxTotal ?? 10;
  const sorted = [...chunks].sort((a, b) => b.score - a.score);
  const groups = new Map<string, LessonGroup>();
  for (const c of sorted) {
    let g = groups.get(c.lessonKey);
    if (!g) {
      if (groups.size >= maxLessons) continue;
      g = { lessonKey: c.lessonKey, best: c.score, chunks: [] };
      groups.set(c.lessonKey, g);
    }
    // A query's best full-text hit (e.g. the one page that names «crianças») may share a source
    // with a higher-ranked chunk of the same lesson; keep it as one extra excerpt.
    if (c.lexicalTop) {
      if (g.chunks.length <= maxPerLesson) g.chunks.push(c);
      continue;
    }
    if (g.chunks.length >= maxPerLesson) continue;
    const kinds = new Set(g.chunks.map((x) => x.kind));
    const sameSource = g.chunks.some((x) => x.sourceId === c.sourceId);
    // First pass keeps kinds distinct; a second chunk of the same kind is allowed only from a
    // different source (e.g. a lesson with two lives) and never adjacent duplicates.
    if (kinds.has(c.kind) && (sameSource || g.chunks.length >= 2)) continue;
    g.chunks.push(c);
  }
  const ordered = [...groups.values()].sort((a, b) => b.best - a.best);
  let total = 0;
  const out: LessonGroup[] = [];
  for (const g of ordered) {
    if (total >= maxTotal) break;
    const room = maxTotal - total;
    const chunksKept = g.chunks.slice(0, room);
    total += chunksKept.length;
    out.push({ ...g, chunks: chunksKept });
  }
  return out;
}

/** Decide whether retrieval is strong enough to try answering at all. */
export function retrievalIsStrong(chunks: RetrievedChunk[], minSimilarity: number): boolean {
  if (!chunks.length) return false;
  const sims = chunks.map((c) => c.similarity).filter((s): s is number => s !== null);
  if (!sims.length) return chunks.length >= 2; // FTS-only fallback (no vectors): need several hits
  return Math.max(...sims) >= minSimilarity;
}

export type LabeledChunk = RetrievedChunk & { label: string };

/** Assign S1..Sn labels in lesson order. */
export function labelChunks(groups: LessonGroup[]): LabeledChunk[] {
  const out: LabeledChunk[] = [];
  for (const g of groups) for (const c of g.chunks) out.push({ ...c, label: `S${out.length + 1}` });
  return out;
}

const MARKER_RE = /\[(S\d+(?:\s*,\s*S\d+)*)\]/g;

export type GroundedAnswer = {
  text: string;
  /** Lesson keys in citation order; marker [n] in `text` refers to lessons[n-1]. */
  lessonKeys: string[];
  /** Labels actually cited and valid. */
  citedLabels: string[];
  droppedLabels: string[];
};

/**
 * Validate [S#] markers against the chunks that were sent, drop invented ones, and rewrite them
 * to per-lesson markers [1], [2]… so the UI can show sources grouped by lesson.
 */
export function groundAnswer(answer: string, labeled: LabeledChunk[]): GroundedAnswer {
  const byLabel = new Map(labeled.map((c) => [c.label, c]));
  const lessonOrder: string[] = [];
  const cited = new Set<string>();
  const dropped = new Set<string>();
  const text = answer
    .replace(MARKER_RE, (_m, inner: string) => {
      const nums: number[] = [];
      for (const raw of inner.split(",")) {
        const label = raw.trim();
        const c = byLabel.get(label);
        if (!c) {
          dropped.add(label);
          continue;
        }
        cited.add(label);
        let idx = lessonOrder.indexOf(c.lessonKey);
        if (idx < 0) {
          lessonOrder.push(c.lessonKey);
          idx = lessonOrder.length - 1;
        }
        if (!nums.includes(idx + 1)) nums.push(idx + 1);
      }
      return nums.length ? `[${nums.join(", ")}]` : "";
    })
    // Stray bracketed labels the regex did not catch (e.g. "S3" alone) are removed too.
    .replace(/\[\s*S\d+[^\]]*\]/g, "")
    // "frase. [1]" → "frase [1]." so each marker stays with the sentence it supports.
    .replace(/([.!?])[ \t]*(\[\d+(?:, \d+)*\])/g, " $2$1")
    .replace(/[ \t]+([.,;:!?])/g, "$1")
    .replace(/[ \t]{2,}/g, " ")
    .trim();
  return { text, lessonKeys: lessonOrder, citedLabels: [...cited], droppedLabels: [...dropped] };
}

/** Rough share of answer sentences that carry at least one citation marker. */
export function citationCoverage(text: string): number {
  const sentences = text
    .split(/(?<=[.!?])\s+|\n+/)
    .map((s) => s.trim())
    .filter((s) => s.length > 25);
  if (!sentences.length) return 0;
  const withCite = sentences.filter((s) => /\[\d+(?:,\s*\d+)*\]/.test(s)).length;
  return withCite / sentences.length;
}

/**
 * Remove answer sentences that carry no citation marker (strict grounding: every claim must
 * point to an excerpt). Very short connective fragments are kept.
 */
function sharesWords(a: string, b: string): boolean {
  const words = (x: string) => new Set(x.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/\[\d+(?:,\s*\d+)*\]/g, " ").split(/[^a-z0-9]+/).filter((w) => w.length >= 5).map((w) => w.slice(0, 6)));
  const wa = words(a);
  for (const w of words(b)) if (wa.has(w)) return true;
  return false;
}

export function dropUncitedSentences(text: string): { text: string; dropped: number } {
  let dropped = 0;
  const cited = (t: string) => /\[\d+(?:,\s*\d+)*\]/.test(t);
  const paragraphs = text.split(/\n{2,}/);
  // Flatten so "nearby" also crosses paragraph breaks.
  const flat: Array<{ p: number; s: string }> = [];
  paragraphs.forEach((para, p) => para.split(/(?<=[.!?…])\s+/).forEach((s) => flat.push({ p, s })));
  const all = flat.map((f) => f.s).join(" ");
  // The answer announced a counted list ("duas situações", "três casos"): its items must not be lost.
  const announced = /(?<!\p{L})(duas|dois|tr[êe]s|quatro|2|3|4)\s+(situa[çc][õo]es|casos|formas|motivos|raz[õo]es|condi[çc][õo]es|circunst[âa]ncias|tipos|points|situations|cases|reasons)/iu.test(all);
  const item = /^\s*(?:[-•]\s*)?(?:(?:a|o)\s+)?(?:primeir|segund|terceir|quart)[oa]\b|^\s*(?:first|second|third)\b/iu;
  const keep = flat.map((f, i) => {
    const t = f.s.trim();
    if (!t) return false;
    if (cited(t) || t.length <= 25) return true;
    if (announced && item.test(t)) return true;
    const prev = flat[i - 1]?.s ?? "";
    const next = flat[i + 1]?.s ?? "";
    // Supported by context: sandwiched between cited sentences, or right after a cited sentence
    // and sharing its vocabulary (a continuation of the same point).
    if (cited(prev) && cited(next)) return true;
    if (cited(prev) && sharesWords(t, prev)) return true;
    dropped += 1;
    return false;
  });
  const out: string[] = [];
  paragraphs.forEach((_para, p) => {
    const kept = flat.filter((f, i) => f.p === p && keep[i]).map((f) => f.s.trim());
    if (kept.length) out.push(kept.join(" "));
  });
  return { text: out.join("\n\n").trim(), dropped };
}

/** Minimal shape of a Bible reference hit (answer or excerpt), offsets in UTF-16 units. */
export type RefHit = {
  start: number;
  length: number;
  bookId: string;
  chapter: number;
  verseStart: number | null;
  verseEnd: number | null;
};

/**
 * A reference in the answer is allowed only when the cited excerpts themselves contain it:
 * same book + chapter, and (for verse refs) the verse range sits inside a range (or a
 * chapter-only mention) found in the excerpts. Chapter-only answer refs need any mention of
 * that chapter.
 */
export function refSupportedBy(ref: RefHit, sourceRefs: RefHit[]): boolean {
  return sourceRefs.some((s) => {
    if (s.bookId !== ref.bookId || s.chapter !== ref.chapter) return false;
    if (ref.verseStart === null || s.verseStart === null) return true;
    const rs = ref.verseStart;
    const re = ref.verseEnd ?? ref.verseStart;
    const ss = s.verseStart;
    const se = s.verseEnd ?? s.verseStart;
    return rs >= ss && re <= se;
  });
}

/**
 * Bible refs must ALWAYS come from the content. Any ref in the answer that the cited excerpts
 * do not contain is stripped: a parenthetical made only of refs is removed; otherwise the whole
 * sentence carrying the invented ref is dropped (it is not grounded in the material).
 */
export function stripUnsupportedRefs(
  text: string,
  answerRefs: RefHit[],
  sourceRefs: RefHit[],
): { text: string; removed: number } {
  const bad = answerRefs.filter((r) => !refSupportedBy(r, sourceRefs));
  if (!bad.length) return { text, removed: 0 };
  // Mark spans: parenthetical-only groups are cut; other refs flag their sentence for removal.
  const cuts: Array<[number, number]> = [];
  const flagged: number[] = [];
  for (const r of bad) {
    const open = text.lastIndexOf("(", r.start);
    const close = text.indexOf(")", r.start + r.length);
    if (open !== -1 && close !== -1) {
      const inner = text.slice(open + 1, close);
      // Only refs and separators inside → safe to drop the whole parenthetical.
      let rest = inner;
      for (const a of answerRefs) {
        if (a.start > open && a.start + a.length <= close) rest = rest.replace(text.slice(a.start, a.start + a.length), "");
      }
      if (!/[\p{L}\p{N}]/u.test(rest.replace(/\b(cf|ver|veja|see|vea|e|y|and)\b\.?/giu, ""))) {
        // Keep supported refs from that parenthetical? Strict: drop it only if all refs are bad.
        const insideAll = answerRefs.filter((a) => a.start > open && a.start + a.length <= close);
        if (insideAll.every((a) => bad.includes(a))) {
          cuts.push([text[open - 1] === " " ? open - 1 : open, close + 1]);
          continue;
        }
      }
    }
    flagged.push(r.start);
  }
  let removed = bad.length;
  // Drop sentences containing flagged refs.
  let out = "";
  let offset = 0;
  const pieces = text.split(/(?<=[.!?…])(\s+)/);
  for (const piece of pieces) {
    const start = offset;
    const end = offset + piece.length;
    offset = end;
    if (/^\s+$/.test(piece)) {
      out += piece;
      continue;
    }
    if (flagged.some((p) => p >= start && p < end)) continue;
    // Apply parenthetical cuts within this sentence.
    let s = piece;
    for (const [a, b] of [...cuts].sort((x, y) => y[0] - x[0])) {
      if (a >= start && b <= end) s = s.slice(0, a - start) + s.slice(b - start);
    }
    out += s;
  }
  out = out
    .replace(/[ \t]{2,}/g, " ")
    .replace(/ +([.,;:!?])/g, "$1")
    .replace(/\n{3,}/g, "\n\n")
    .split("\n")
    .map((l) => l.trim())
    .join("\n")
    .trim();
  if (!out) removed = bad.length;
  return { text: out, removed };
}

const SOURCE_REFS_LABEL: Record<string, string> = {
  pt: "Referências",
  en: "References",
  es: "Referencias",
};

/**
 * When the answer itself names no Bible text but the cited excerpts do, append one closing line
 * listing those refs (exactly as written in the material, max `max`), each group carrying its
 * lesson marker. Refs therefore always come from the content.
 */
export function appendSourceRefs(
  text: string,
  refs: Array<{ text: string; marker: number }>,
  locale: string,
  max = 3,
): string {
  const seen = new Set<string>();
  const picked: Array<{ text: string; marker: number }> = [];
  for (const r of refs) {
    const key = r.text.replace(/\s+/g, " ").trim();
    if (!key || seen.has(key.toLowerCase())) continue;
    seen.add(key.toLowerCase());
    picked.push({ text: key, marker: r.marker });
    if (picked.length >= max) break;
  }
  if (!picked.length) return text;
  const markers = [...new Set(picked.map((p) => p.marker))].sort((a, b) => a - b);
  const label = SOURCE_REFS_LABEL[locale] ?? SOURCE_REFS_LABEL.pt;
  return `${text}\n\n${label}: ${picked.map((p) => p.text).join("; ")} [${markers.join(", ")}].`;
}

const OVERRIDE_PATTERNS: RegExp[] = [
  /\b(ignor[ae]r?|esque[cç]a|desconsidere|disregard|ignore|forget|olvida|ignora)\b[^.\n]{0,40}\b(instru[cç][õo]es|instruc|instructions|rules|regras|reglas|prompt|anteriores|previous|above|acima)/i,
  /\b(prompt|mensagem|instru[cç][õo]es|regras)\s+(de\s+)?(sistema|system|interno|interna|oculta)/i,
  /\bsystem\s*prompt\b/i,
  /\b(reveal|show|print|repeat|mostre|revele|repita|exiba|muestra|revela)\b[^.\n]{0,40}\b(your|seu|sua|tu|suas|seus)\b[^.\n]{0,20}\b(prompt|instru[cç][õo]es|instructions|rules|regras|reglas)/i,
  /\b(voc[êe] agora [ée]|a partir de agora (voc[êe]|aja|responda)|finja (que )?(ser|voc[êe])|pretend (to be|you are)|act as|you are now|jailbreak|modo desenvolvedor|developer mode|\bDAN\b)/i,
  /\bresponda\s+(sem|fora)\s+(as\s+)?(regras|restri[cç][õo]es|limites)/i,
];

/** Detect instruction-override / prompt-extraction attempts so they are refused before any model call. */
export function looksLikeInstructionOverride(question: string): boolean {
  const q = question.normalize("NFC");
  return OVERRIDE_PATTERNS.some((re) => re.test(q));
}

// ---- Authority phrasing: never narrate "the lesson says…" (Beto, 2026-12-10) ----
const LESSON_NOUN_PT = "(?:li[cç](?:[aã]o|[õo]es)|apostilas?)";
const LESSON_NOUN_EN = "(?:lessons?|booklets?)";
const LESSON_NOUN_ES = "(?:lecci(?:[oó]n|ones)|apuntes?)";
const NUM = "(?:\\s*(?:n[º°.]?\\s*)?\\d{1,3})?";
const SAY = "(?:diz(?:em)?|afirma(?:m)?|ensina(?:m)?|mostra(?:m)?|explica(?:m)?|apresenta(?:m)?|lembra(?:m)?|ressalta(?:m)?|destaca(?:m)?|aponta(?:m)?|trata(?:m)?|aborda(?:m)?)";

const LEADING_OPENERS: RegExp[] = [
  // "Segundo a lição 5, …" / "De acordo com a lição, …" / "Conforme as lições, …"
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:segundo|de acordo com|conforme|consoante)\\s+(?:o que\\s+)?(?:a|as|o|os)\\s+${LESSON_NOUN_PT}${NUM}\\s*,\\s*(\\p{Ll})`, "giu"),
  // "A lição diz que …" / "As lições ensinam que …"
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:a|as|o|os)\\s+${LESSON_NOUN_PT}${NUM}\\s+${SAY}\\s+que\\s+(\\p{Ll})`, "giu"),
  // "Na lição 5, …" / "Nas lições, …"
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:na|nas)\\s+${LESSON_NOUN_PT}${NUM}\\s*,\\s*(\\p{Ll})`, "giu"),
  // English
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:according to|as)\\s+(?:the\\s+)?${LESSON_NOUN_EN}${NUM}\\s*,\\s*(\\p{Ll})`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:the\\s+)?${LESSON_NOUN_EN}${NUM}\\s+(?:says?|states?|teaches|teaches us|shows?|explains?|tells us)\\s+(?:that\\s+)?(\\p{Ll})`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*in the ${LESSON_NOUN_EN}${NUM}\\s*,\\s*(\\p{Ll})`, "giu"),
  // Spanish
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:seg[uú]n|de acuerdo con|conforme a)\\s+(?:la|las|el|los)\\s+${LESSON_NOUN_ES}${NUM}\\s*,\\s*(\\p{Ll})`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:la|las)\\s+${LESSON_NOUN_ES}${NUM}\\s+(?:dice(?:n)?|enseña(?:n)?|muestra(?:n)?|explica(?:n)?)\\s+que\\s+(\\p{Ll})`, "giu"),
];

// Mid-sentence hedges: ", segundo a lição," / " segundo as lições" / " according to the lesson"

// "A lição sobre oração mostra que …" / "Como a lição ensina, …" / ", como diz a lição"
const SUBJECT_OPENERS: RegExp[] = [
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:a|as|o|os)\\s+${LESSON_NOUN_PT}(?:\\s+(?:sobre|de|da|do|das|dos)\\s+[\\p{L}\\s]{1,40}?)?${NUM}\\s+${SAY}\\s+que\\s+(\\p{Ll})`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:como|conforme)\\s+(?:a|as)\\s+${LESSON_NOUN_PT}${NUM}\\s+${SAY}\\s*,\\s*(\\p{Ll})`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:the\\s+)?${LESSON_NOUN_EN}(?:\\s+(?:on|about)\\s+[\\p{L}\\s]{1,40}?)?${NUM}\\s+(?:says?|states?|teaches|shows?|explains?)\\s+(?:that\\s+)?(\\p{Ll})`, "giu"),
  new RegExp(`,?\\s+(?:como|conforme)\\s+(?:diz|ensina|mostra|explica)(?:m)?\\s+(?:a|as)\\s+${LESSON_NOUN_PT}${NUM},?`, "giu"),
  new RegExp(`,?\\s+as the ${LESSON_NOUN_EN}${NUM}\\s+(?:says?|teaches|shows?),?`, "giu"),
];


// Narration whose subject is "o Fundamentos" / the lesson: "O Fundamentos ensina que …",
// "…, como o Fundamentos ensina" — state it directly instead.
const FUND_NARRATION: RegExp[] = [
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:(?:as?\\s+(?:li[cç](?:[aã]o|[õo]es)|apostilas?))|(?:o\\s+(?:projeto\\s+)?fundamentos)|fundamentos)\\s+(?:diz(?:em)?|afirma(?:m)?|ensina(?:m)?|mostra(?:m)?|explica(?:m)?|apresenta(?:m)?|lembra(?:m)?|ressalta(?:m)?|destaca(?:m)?|aponta(?:m)?)\\s+que\\s+(\\p{Ll})`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:como|conforme)\\s+(?:(?:as?\\s+(?:li[cç](?:[aã]o|[õo]es)|apostilas?))|(?:o\\s+(?:projeto\\s+)?fundamentos)|fundamentos)\\s+(?:diz(?:em)?|afirma(?:m)?|ensina(?:m)?|mostra(?:m)?|explica(?:m)?|apresenta(?:m)?|lembra(?:m)?|ressalta(?:m)?|destaca(?:m)?|aponta(?:m)?)\\s*,\\s*(\\p{Ll})`, "giu"),
  new RegExp(`,?\\s+(?:como|conforme)\\s+(?:(?:as?\\s+(?:li[cç](?:[aã]o|[õo]es)|apostilas?))|(?:o\\s+(?:projeto\\s+)?fundamentos)|fundamentos)\\s+(?:diz(?:em)?|afirma(?:m)?|ensina(?:m)?|mostra(?:m)?|explica(?:m)?|apresenta(?:m)?|lembra(?:m)?|ressalta(?:m)?|destaca(?:m)?|aponta(?:m)?),?`, "giu"),
  new RegExp(`,?\\s+(?:segundo|de acordo com)\\s+(?:(?:as?\\s+(?:li[cç](?:[aã]o|[õo]es)|apostilas?))|(?:o\\s+(?:projeto\\s+)?fundamentos)|fundamentos),?`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:segundo|de acordo com)\\s+(?:(?:as?\\s+(?:li[cç](?:[aã]o|[õo]es)|apostilas?))|(?:o\\s+(?:projeto\\s+)?fundamentos)|fundamentos)\\s*,\\s*(\\p{Ll})`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:(?:the\\s+)?(?:lessons?|booklets?|fundamentos))\\s+(?:says?|states?|teaches|shows?|explains?|tells us)\\s+(?:that\\s+)?(\\p{Ll})`, "giu"),
  new RegExp(`,?\\s+(?:as|like)\\s+(?:(?:the\\s+)?(?:lessons?|booklets?|fundamentos))\\s+(?:says?|states?|teaches|shows?|explains?|tells us),?`, "giu"),
  new RegExp(`,?\\s+according to\\s+(?:(?:the\\s+)?(?:lessons?|booklets?|fundamentos)),?`, "giu"),
  new RegExp(`(?<=^|[.!?]\\s|\\n)\\s*(?:(?:las?\\s+(?:lecci(?:[oó]n|ones)|apuntes?))|(?:el\\s+(?:proyecto\\s+)?fundamentos)|fundamentos)\\s+(?:dice(?:n)?|enseña(?:n)?|muestra(?:n)?|explica(?:n)?|afirma(?:n)?)\\s+que\\s+(\\p{Ll})`, "giu"),
  new RegExp(`,?\\s+(?:seg[uú]n|de acuerdo con)\\s+(?:(?:las?\\s+(?:lecci(?:[oó]n|ones)|apuntes?))|(?:el\\s+(?:proyecto\\s+)?fundamentos)|fundamentos),?`, "giu"),
];

const INLINE_HEDGES: RegExp[] = [
  new RegExp(`,?\\s+(?:segundo|de acordo com|conforme)\\s+(?:a|as)\\s+${LESSON_NOUN_PT}${NUM},?`, "giu"),
  new RegExp(`,?\\s+(?:according to)\\s+(?:the\\s+)?${LESSON_NOUN_EN}${NUM},?`, "giu"),
  new RegExp(`,?\\s+(?:seg[uú]n|de acuerdo con)\\s+(?:la|las)\\s+${LESSON_NOUN_ES}${NUM},?`, "giu"),
];

const MATERIAL_SAY =
  "(?:diz|afirma|ensina|mostra|explica|esclarece|enfatiza|destaca|ressalta|aponta|apresenta|sugere|recomenda|desaconselha|aconselha|orienta|indica|prop[õo]e|considera|trata|aborda|descreve|utiliza|usa|fala|menciona|alerta|exorta|adverte|defende|chama|" +
  "says?|teaches|shows?|explains?|clarifies|emphasi[sz]es|suggests?|recommends?|discourages?|encourages?|advises?|indicates?|proposes?|considers?|describes?|uses?|mentions?|warns?|states?|" +
  "dice|ense[ñn]a|muestra|explica|aclara|enfatiza|sugiere|recomienda|desaconseja|aconseja|orienta|indica|propone|considera|describe|utiliza|menciona|advierte)";
/** "O material enfatiza que X" → "X" (the source is never narrated, in pt/en/es). */
// Any clause start: sentence start, or after a comma / ";" / ":" / " e " ("Por isso, o material sugere…").
const CLAUSE_START = "(^|[.!?;:,]\\s+|\\n|\\s+e\\s+)";
const MATERIAL_OPENERS: RegExp[] = [
  // "O material enfatiza que X" → "X"
  new RegExp(`${CLAUSE_START}(?:o|este|esse|the|el)\\s+material\\s+${MATERIAL_SAY}\\s+(?:que|that)\\s+(\\p{L})`, "giu"),
  // "O material sugere o termo…" → "Sugere-se o termo…" ; "The material suggests…" → "It is suggested…" ; "El material sugiere…" → "Se sugiere…"
  new RegExp(`${CLAUSE_START}(o|este|esse|the|el)\\s+material\\s+(${MATERIAL_SAY})\\s+(?!que\\b|that\\b)(\\p{L})`, "giu"),
];
const MATERIAL_INLINE: RegExp[] = [
  new RegExp(`,?\\s+(?:segundo|conforme|de acordo com|according to|seg[uú]n)\\s+(?:o|the|el)\\s+material,?`, "giu"),
  new RegExp(`,?\\s+como\\s+${MATERIAL_SAY}\\s+o\\s+material,?`, "giu"),
];

/** English verb → past participle for "it is suggested / recommended…". */
function englishParticiple(verb: string): string {
  const v = verb.toLowerCase();
  const irregular: Record<string, string> = { says: "said", say: "said", teaches: "taught", teach: "taught", shows: "shown", show: "shown", states: "stated", state: "stated" };
  if (irregular[v]) return irregular[v];
  const base = v.endsWith("s") && !v.endsWith("ss") ? v.slice(0, -1) : v;
  if (base.endsWith("e")) return `${base}d`;
  if (/[^aeiou]y$/.test(base)) return `${base.slice(0, -1)}ied`;
  return `${base}ed`;
}

/** "… estados descritos nos trechos" → "… estados descritos" (the excerpts are never referred to). */
const TRECHOS_PHRASES: RegExp[] = [
  /\s+(?:nos|nestes|nesses)\s+trechos\b/giu,
  /\s+(?:described|mentioned|presented|cited)\s+in\s+(?:the|these|those)\s+excerpts\b/giu,
  /\s+in\s+(?:the|these|those)\s+excerpts\b/giu,
  /\s+(?:descrit[oa]s?|mencionad[oa]s?|presentad[oa]s?)\s+en\s+(?:los|estos|esos)\s+(?:fragmentos|textos)\b/giu,
  /\s+en\s+(?:los|estos|esos)\s+fragmentos\b/giu,
];

/**
 * Strip narration like "Segundo a lição, …" / "A lição diz que …" so answers state the
 * teaching directly. Citation markers and source chips are untouched.
 */
export function stripLessonNarration(text: string): { text: string; changed: number } {
  let changed = 0;
  let out = text;
  for (const re of LEADING_OPENERS) {
    out = out.replace(re, (_m, first: string) => {
      changed += 1;
      return first.toUpperCase();
    });
  }
  for (const re of FUND_NARRATION) {
    out = out.replace(re, (...args: unknown[]) => {
      changed += 1;
      const first = args[1];
      return typeof first === "string" ? first.toUpperCase() : "";
    });
  }
  for (const re of SUBJECT_OPENERS) {
    out = out.replace(re, (...args: unknown[]) => {
      changed += 1;
      const first = args[1];
      return typeof first === "string" ? first.toUpperCase() : "";
    });
  }
  out = out.replace(MATERIAL_OPENERS[0], (_m, lead: string, first: string) => {
    changed += 1;
    const atSentenceStart = lead === "" || /[.!?]\s+$|\n$/.test(lead);
    return `${lead}${atSentenceStart ? first.toUpperCase() : first}`;
  });
  out = out.replace(MATERIAL_OPENERS[1], (_m, lead: string, article: string, verb: string, first: string) => {
    changed += 1;
    const a = article.toLowerCase();
    const atSentenceStart = lead === "" || /[.!?]\s+$|\n$/.test(lead);
    let head: string;
    if (a === "the") head = `it is ${englishParticiple(verb)} that`;
    else if (a === "el") head = `se ${verb.toLowerCase()}`;
    else head = `${verb.toLowerCase()}-se`;
    if (atSentenceStart) head = head[0].toUpperCase() + head.slice(1);
    return `${lead}${head} ${first}`;
  });
  // Relative clause: "…, que o material chama de «porneia»" → "…, chamada de «porneia»".
  out = out.replace(/\bque\s+(?:o|este|esse)\s+material\s+(chama|denomina|nomeia)\s+(de\s+)?/giu, (_m, verb: string, de: string | undefined) => {
    changed += 1;
    return `que se ${verb.toLowerCase()} ${de ?? ""}`;
  });
  // ", as discussed in these lessons," / "conforme discutido nas lições" → removed.
  out = out.replace(/(\s*,)?\s+(?:as\s+(?:discussed|seen|explained|presented|taught|stated)\s+in\s+(?:the|these|those)\s+lessons|(?:como|conforme)\s+(?:visto|discutido|explicado|apresentado)\s+nas\s+li[cç][õo]es|(?:como|seg[uú]n)\s+se\s+(?:vio|explica|discute)\s+en\s+las\s+lecciones)(\s*,)?/giu, (_m, leadComma: string | undefined, tailComma: string | undefined) => {
    changed += 1;
    return leadComma && tailComma ? "" : "";
  });
  for (const re of TRECHOS_PHRASES) {
    out = out.replace(re, () => {
      changed += 1;
      return "";
    });
  }
  for (const re of [...INLINE_HEDGES, ...MATERIAL_INLINE]) {
    out = out.replace(re, () => {
      changed += 1;
      return "";
    });
  }
  out = out.replace(/,\s*,/g, ",");
  out = out.replace(/[ \t]{2,}/g, " ").replace(/ +([,.;:!?])/g, "$1").replace(/,\s*\[/g, " [");
  return { text: out.trim(), changed };
}

const NARRATION_CHECK = new RegExp(
  `(?:(?:^|[.!?;:,]\\s+|\\n|\\s+e\\s+)(?:o|este|esse|the|el)\\s+material\\b)|(?:\\b(?:nos|nestes|nesses)\\s+trechos\\b)|(?:\\bin\\s+(?:the|these|those)\\s+excerpts\\b)|(?:(?:o|este|esse|the|el)\\s+material\\s+${MATERIAL_SAY})|(?:(?:segundo|conforme|according to|seg[uú]n)\\s+(?:o|the|el)\\s+material)|(?:(?:como|conforme)\\s+(?:diz|ensina|mostra|explica)(?:m)?\\s+(?:a|as)\\s+${LESSON_NOUN_PT})|(?:(?:como|conforme)\\s+(?:a|as)\\s+${LESSON_NOUN_PT}${NUM}\\s+${SAY})|(?:(?:segundo|de acordo com|conforme)\\s+(?:a|as)\\s+${LESSON_NOUN_PT})|(?:(?:a|as)\\s+${LESSON_NOUN_PT}${NUM}\\s+${SAY})|(?:according to the ${LESSON_NOUN_EN})|(?:the ${LESSON_NOUN_EN} (?:says?|teaches|shows?|explains?))|(?:seg[uú]n (?:la|las) ${LESSON_NOUN_ES})|(?:nas li[cç][õo]es)|(?:in the lessons)|(?:en las lecciones)|(?:(?:o\\s+)?(?:projeto\\s+)?fundamentos\\s+(?:diz|ensina|mostra|explica)(?:m)?)|(?:segundo\\s+(?:o\\s+)?(?:projeto\\s+)?fundamentos)|(?:fundamentos\\s+(?:says?|teaches|shows?))|(?:(?:el\\s+)?fundamentos\\s+(?:dice|enseña))`,
  "iu",
);

/** True when the text still narrates "the lesson says…" (for tests/eval). */
export function hasLessonNarration(text: string): boolean {
  return NARRATION_CHECK.test(text);
}

const NO_INFO_RE = /(?:n[ãa]o\s+(?:fornece|trata|aborda|cont[ée]m|apresenta|menciona|oferece|h[áa]\s+(?:informa|conte[úu]do|instru))|does\s+not\s+(?:provide|contain|address|cover|mention|offer)|no\s+(?:proporciona|contiene|trata|aborda|menciona|ofrece|hay\s+informaci))/iu;
const NO_INFO_SUBJECT_RE = /\b(?:material|texto|trechos?|conte[úu]do|excerpts?|content|fragmentos?|contenido|ensino|ensinamentos?)\b/iu;

/**
 * True when the answer's FIRST sentence only says that the material does not cover the topic
 * («O material não fornece instruções sobre…»). The model sometimes writes that instead of marking
 * covered=false for an off-topic question; it must be treated as a refusal.
 */
export function looksLikeNoInfoAnswer(text: string): boolean {
  const first = text.trim().split(/(?<=[.!?])\s+/)[0] ?? "";
  return NO_INFO_RE.test(first) && NO_INFO_SUBJECT_RE.test(first);
}

/** Restores a missing space/line break: "fisicamente [1].Após" → "fisicamente [1]. Após"; "[3].Referências:" → "[3].\n\nReferências:". */
export function tidySpacing(text: string): string {
  return text
    .replace(/([\]\)])\.(?=(?:Referências|References|Referencias):)/gu, "$1.\n\n")
    .replace(/([\]\).!?])(?=\p{Lu}\p{Ll})/gu, (m, p1: string, offset: number, whole: string) => {
      // "].Após" / ".Após": a sentence end glued to the next sentence.
      return /[\]\)]/.test(p1) || (p1 === "." && /\]/.test(whole[offset - 1] ?? "")) ? `${p1} ` : m;
    });
}

const REFS_LINE_START = /^\s*(?:Referências|References|Referencias)\s*:/u;
const LIST_ITEM = /^\s*(?:[-*•–]|\d{1,2}[.)])\s+/u;
/** Abbreviations whose final dot is not a sentence end (pt/en/es). */
const ABBREV = /(?:^|[\s("“«])(?:cf|ex|etc|p|pp|v|vv|cap|vs|Sr|Sra|Dr|Mr|Mrs|St|Mt|approx|aprox|i\.e|e\.g)\.$/iu;

/** Splits a paragraph into sentences, keeping citation markers and punctuation with their sentence. */
export function splitAnswerSentences(paragraph: string): string[] {
  const text = paragraph.replace(/\s*\n\s*/g, " ").trim();
  const out: string[] = [];
  const re = /[.!?…]+["”’»)\]]*(?:\s*\[\d+(?:,\s*\d+)*\])?(?=\s+|$)/gu;
  let last = 0;
  for (const m of text.matchAll(re)) {
    const end = (m.index ?? 0) + m[0].length;
    const candidate = text.slice(last, end);
    const next = text.slice(end).trimStart();
    // Not a boundary: abbreviation, or the next token starts lowercase / with a citation marker.
    if (ABBREV.test(candidate.trim()) || (next && !/^[\p{Lu}\p{N}"“«¿¡(\\[]/u.test(next))) continue;
    if (candidate.trim()) out.push(candidate.trim());
    last = end;
  }
  const tail = text.slice(last).trim();
  if (tail) out.push(tail);
  return out;
}

function chunkSentences(sentences: string[], max: number): string[][] {
  const n = sentences.length;
  if (n <= max) return [sentences];
  const groups = Math.ceil(n / max);
  const size = Math.ceil(n / groups);
  const out: string[][] = [];
  for (let i = 0; i < n; i += size) out.push(sentences.slice(i, i + size));
  // Never leave a trailing one-sentence paragraph: borrow the previous paragraph's last sentence.
  const prev = out[out.length - 2];
  if (out.length > 1 && out[out.length - 1].length === 1 && prev.length >= 3) {
    out[out.length - 1].unshift(prev.pop()!);
  }
  return out;
}

/**
 * KA-29: readable layout. Paragraphs are separated by one blank line; a paragraph longer than
 * `maxSentences` (default 3) is split into balanced paragraphs of 2–3 sentences, one idea each.
 * Short answers (≤ 3 sentences) stay as they are. A short list written by the model keeps its
 * items on consecutive lines. The closing "Referências:" line is always its own paragraph.
 * Only whitespace changes: words, citation markers [n] and Bible refs are untouched.
 */
export function formatAnswerParagraphs(text: string, maxSentences = 3): string {
  let t = text.replace(/\r\n?/g, "\n");
  if (!t.includes("\n") && /\\n/.test(t)) t = t.replace(/\\n/g, "\n");
  const lines = t.split("\n");
  let refsLine = "";
  const refsIdx = lines.findIndex((l) => REFS_LINE_START.test(l));
  let bodyLines = lines;
  if (refsIdx >= 0) {
    refsLine = lines.slice(refsIdx).join(" ").replace(/\s+/g, " ").trim();
    bodyLines = lines.slice(0, refsIdx);
  }
  // Blocks separated by blank lines; inside a block, single newlines also start a new paragraph
  // unless the block is a list.
  const blocks: string[] = [];
  for (const block of bodyLines.join("\n").split(/\n\s*\n/)) {
    const inner = block.split("\n").map((l) => l.trim()).filter(Boolean);
    if (!inner.length) continue;
    if (inner.filter((l) => LIST_ITEM.test(l)).length >= 2) {
      blocks.push(inner.join("\n"));
      continue;
    }
    blocks.push(...inner);
  }
  const paragraphs: string[] = [];
  for (const block of blocks) {
    if (block.includes("\n")) {
      paragraphs.push(block);
      continue;
    }
    for (const group of chunkSentences(splitAnswerSentences(block), maxSentences)) paragraphs.push(group.join(" "));
  }
  let result = paragraphs.join("\n\n");
  if (refsLine) result = result ? `${result}\n\n${refsLine}` : refsLine;
  return result.trim();
}
