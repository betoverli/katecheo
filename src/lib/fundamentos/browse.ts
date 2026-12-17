/**
 * KA-27 Fundamentos browse catalog: cycles (1..15) with their lessons in order, plus lessons
 * without a cycle (e.g. L1.1, the special "currículo" live) in a separate list. Pure (no I/O).
 */
import type { CatalogLessonRow, CatalogSourceRow } from "./store.server";

export type CatalogSourceDTO = { kind: "edited" | "live"; url: string; durationS: number | null };

export type CatalogLessonDTO = {
  lessonKey: string;
  number: number | null;
  title: string;
  author: string | null;
  authorAvatarUrl: string | null;
  description: string | null;
  thumbUrl: string | null;
  pdfUrl: string | null;
  pageUrl: string | null;
  spotifyUrl: string | null;
  cycleNumber: number | null;
  cycleTitle: string | null;
  sources: CatalogSourceDTO[];
};

export type CatalogCycleDTO = { number: number; title: string; lessons: CatalogLessonDTO[] };

export type FundCatalog = {
  ok: true;
  version: string;
  cycles: CatalogCycleDTO[];
  /** Lessons outside the numbered cycles (L1.1, specials). */
  extras: CatalogLessonDTO[];
  lessonCount: number;
};

const STATUS_RANK: Record<string, number> = { ready: 0, no_captions: 1, pending: 2, failed: 3 };

function clean(v: string | null | undefined): string | null {
  const t = typeof v === "string" ? v.trim() : "";
  return t ? t : null;
}

function httpsOrPath(v: string | null | undefined): string | null {
  const t = clean(v);
  if (!t) return null;
  return /^https:\/\//i.test(t) || t.startsWith("/") ? t : null;
}

/** One edited + one live per lesson: prefer an ingested source, then the longest recording. */
export function pickSources(rows: CatalogSourceRow[]): CatalogSourceDTO[] {
  const out: CatalogSourceDTO[] = [];
  for (const kind of ["edited", "live"] as const) {
    const best = rows
      .filter((r) => r.kind === kind && httpsOrPath(r.url))
      .sort(
        (a, b) =>
          (STATUS_RANK[a.status] ?? 9) - (STATUS_RANK[b.status] ?? 9) ||
          (Number(b.duration_s) || 0) - (Number(a.duration_s) || 0) ||
          a.url.localeCompare(b.url),
      )[0];
    if (best) {
      const d = Number(best.duration_s);
      out.push({ kind, url: best.url.trim(), durationS: Number.isFinite(d) && d > 0 ? Math.round(d) : null });
    }
  }
  return out;
}

function lessonSortKey(l: CatalogLessonRow): [number, number, string] {
  const order = Number(l.cycle_order);
  const num = Number(l.number);
  return [
    Number.isFinite(order) && order > 0 ? order : Number.POSITIVE_INFINITY,
    Number.isFinite(num) && l.number !== null ? num : Number.POSITIVE_INFINITY,
    l.lesson_key,
  ];
}

function compareLessons(a: CatalogLessonRow, b: CatalogLessonRow): number {
  const ka = lessonSortKey(a);
  const kb = lessonSortKey(b);
  // Number first (the site orders by lesson number); cycle_order only breaks ties.
  if (ka[1] !== kb[1]) return ka[1] - kb[1];
  if (ka[0] !== kb[0]) return ka[0] - kb[0];
  return ka[2].localeCompare(kb[2], "pt-BR", { numeric: true });
}

/** "L1.1" sorts before "L2"; specials go last. */
function extraSortValue(l: CatalogLessonRow): number {
  const m = /^L(\d+(?:\.\d+)?)$/.exec(l.lesson_key);
  return m ? Number(m[1]) : Number.POSITIVE_INFINITY;
}

export function toLessonDTO(l: CatalogLessonRow, sources: CatalogSourceRow[]): CatalogLessonDTO {
  const cycleNumber = Number.isInteger(Number(l.cycle_number)) && l.cycle_number !== null ? Number(l.cycle_number) : null;
  return {
    lessonKey: l.lesson_key,
    number: l.number === null || l.number === undefined ? null : Number(l.number),
    title: clean(l.title) ?? l.lesson_key,
    author: clean(l.author),
    authorAvatarUrl: httpsOrPath(l.author_avatar_url),
    description: clean(l.description),
    thumbUrl: httpsOrPath(l.thumb_url),
    pdfUrl: httpsOrPath(l.pdf_url),
    pageUrl: httpsOrPath(l.page_url),
    spotifyUrl: httpsOrPath(l.spotify_url),
    cycleNumber,
    cycleTitle: clean(l.cycle_title),
    sources: pickSources(sources),
  };
}

export function buildFundCatalog(lessons: CatalogLessonRow[], sources: CatalogSourceRow[]): FundCatalog {
  const byLesson = new Map<string, CatalogSourceRow[]>();
  for (const s of sources) {
    const list = byLesson.get(s.lesson_key) ?? [];
    list.push(s);
    byLesson.set(s.lesson_key, list);
  }
  const cycles = new Map<number, { title: string | null; rows: CatalogLessonRow[] }>();
  const extras: CatalogLessonRow[] = [];
  for (const l of lessons) {
    const n = Number(l.cycle_number);
    if (l.cycle_number !== null && Number.isInteger(n) && n > 0) {
      const c = cycles.get(n) ?? { title: null, rows: [] };
      c.title = c.title ?? clean(l.cycle_title);
      c.rows.push(l);
      cycles.set(n, c);
    } else {
      extras.push(l);
    }
  }
  const cycleList: CatalogCycleDTO[] = [...cycles.entries()]
    .sort((a, b) => a[0] - b[0])
    .map(([number, c]) => ({
      number,
      title: c.title ?? "",
      lessons: [...c.rows].sort(compareLessons).map((l) => toLessonDTO(l, byLesson.get(l.lesson_key) ?? [])),
    }));
  const extraList = [...extras]
    .sort((a, b) => extraSortValue(a) - extraSortValue(b) || a.lesson_key.localeCompare(b.lesson_key))
    .map((l) => toLessonDTO(l, byLesson.get(l.lesson_key) ?? []));
  const lessonCount = cycleList.reduce((n, c) => n + c.lessons.length, 0) + extraList.length;
  return { ok: true, version: catalogVersion(cycleList, extraList), cycles: cycleList, extras: extraList, lessonCount };
}

/** Small stable fingerprint so the app can tell whether its disk cache is current. */
export function catalogVersion(cycles: CatalogCycleDTO[], extras: CatalogLessonDTO[]): string {
  const text = JSON.stringify([cycles, extras]);
  let h = 2166136261;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return (h >>> 0).toString(16).padStart(8, "0");
}
