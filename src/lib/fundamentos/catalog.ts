/**
 * Fundamentos catalog: lessons from the public listAll API and YouTube video → lesson mapping.
 * Pure helpers (no I/O) so they can be unit-tested; `fetchLessonCatalog` does the network call.
 */

export const FUND_CHANNEL_ID = "UCKbPQyuNaLWLL0gZf1t-MQg";
export const FUND_LIST_ALL_URL = "https://api.fundamentos.me/api/edge/lessons/fundamentos/listAll";
export const FUND_SITE = "https://www.fundamentos.me";

export type FundLesson = {
  lessonKey: string;
  number: number | null;
  title: string;
  slug: string | null;
  cycleNumber: number | null;
  cycleTitle: string | null;
  author: string | null;
  pdfUrl: string | null;
  pageUrl: string | null;
  apiId: string | null;
  /** YouTube ids referenced by the lesson record itself. */
  editedVideoIds: string[];
  liveVideoIds: string[];
  signVideoIds: string[];
};

export type VideoKind = "edited" | "live" | "reprise" | "libras" | "short" | "other";

export function lessonKeyFor(number: number | null, slug: string | null): string {
  if (number !== null && Number.isFinite(number)) return `L${number}`;
  return `special-${(slug || "sem-numero").slice(0, 60)}`;
}

export function youtubeIdFrom(url: unknown): string | null {
  if (typeof url !== "string" || !url) return null;
  const m = url.match(/(?:v=|youtu\.be\/|\/live\/|\/shorts\/|\/embed\/)([A-Za-z0-9_-]{11})/);
  return m ? m[1] : null;
}

type ApiLesson = Record<string, unknown> & {
  number?: number | null;
  title?: string;
  slug?: string;
  id?: string;
  printVersion?: string | null;
  cycle?: { number?: number; title?: string } | null;
  taughtBy?: { name?: string } | null;
};

function str(v: unknown): string | null {
  return typeof v === "string" && v.trim() ? v.trim() : null;
}

export function normalizeApiLessons(raw: unknown): FundLesson[] {
  if (!Array.isArray(raw)) return [];
  const out: FundLesson[] = [];
  for (const item of raw as ApiLesson[]) {
    if (!item || typeof item !== "object") continue;
    if (item.active === false || item.private === true || item.deletedAt) continue;
    const rawNumber = typeof item.number === "number" && Number.isFinite(item.number) ? item.number : null;
    // A few records use decimal numbers (e.g. 1.1): keep them as their own lesson, shown in the title.
    const number = rawNumber !== null && Number.isInteger(rawNumber) ? rawNumber : null;
    const slug = str(item.slug);
    const baseTitle = str(item.title_pt) ?? str(item.title);
    if (!baseTitle) continue;
    const title = number === null && rawNumber !== null ? `${rawNumber} · ${baseTitle}` : baseTitle;
    const ids = (field: string) => {
      const id = youtubeIdFrom(item[field]);
      return id ? [id] : [];
    };
    out.push({
      lessonKey: number !== null ? lessonKeyFor(number, slug) : rawNumber !== null ? `L${rawNumber}` : lessonKeyFor(null, slug),
      number,
      title,
      slug,
      cycleNumber: typeof item.cycle?.number === "number" && Number.isInteger(item.cycle.number) ? item.cycle.number : null,
      cycleTitle: str(item.cycle?.title),
      author: str(item.taughtBy?.name),
      pdfUrl: str(item.printVersion_pt) ?? str(item.printVersion),
      pageUrl: slug ? `${FUND_SITE}/ensinos/${slug}` : null,
      apiId: str(item.id),
      editedVideoIds: ids("urlShortVideo"),
      liveVideoIds: ids("urlLive"),
      signVideoIds: ids("urlSignLanguageVideo"),
    });
  }
  return out;
}

export async function fetchLessonCatalog(fetchImpl: typeof fetch = fetch): Promise<FundLesson[]> {
  const res = await fetchImpl(FUND_LIST_ALL_URL, { headers: { accept: "application/json" } });
  if (!res.ok) throw new Error(`listAll ${res.status}`);
  return normalizeApiLessons(await res.json());
}

/** Lesson number written in a video title: "#147 - …", "… - #003", "#LIBRAS #024 - …". */
export function lessonNumberFromTitle(title: string): number | null {
  const all = [...title.matchAll(/#\s*(\d{1,3})\b/g)];
  if (!all.length) return null;
  return Number(all[all.length - 1][1]);
}

/**
 * Classify a channel video. `tab` is the channel tab it came from when known
 * ("videos" = edited uploads, "streams" = lives, "shorts").
 */
export function classifyVideo(title: string, tab?: "videos" | "streams" | "shorts" | null, durationS?: number | null): VideoKind {
  const t = title.toLowerCase();
  if (tab === "shorts" || /#shorts\b/.test(t) || (durationS != null && durationS > 0 && durationS <= 180)) return "short";
  if (/#?libras\b|#asl\b/.test(t)) return "libras";
  if (/\breprise\b/.test(t)) return "reprise";
  if (tab === "streams") return "live";
  if (tab === "videos") return "edited";
  // Unknown tab (e.g. a WebSub notification): long recordings are lives.
  if (durationS != null && durationS >= 60 * 60) return "live";
  return "edited";
}

export type VideoMapping = {
  videoId: string;
  lessonKey: string | null;
  kind: VideoKind;
  via: "lesson-record" | "title" | "none";
};

/** Map a video to a lesson: the lesson record's own links win, then the "#NNN" in the title. */
export function mapVideoToLesson(
  video: { id: string; title: string; tab?: "videos" | "streams" | "shorts" | null; durationS?: number | null },
  lessons: FundLesson[],
): VideoMapping {
  for (const l of lessons) {
    if (l.editedVideoIds.includes(video.id)) return { videoId: video.id, lessonKey: l.lessonKey, kind: "edited", via: "lesson-record" };
    if (l.liveVideoIds.includes(video.id)) return { videoId: video.id, lessonKey: l.lessonKey, kind: "live", via: "lesson-record" };
    if (l.signVideoIds.includes(video.id)) return { videoId: video.id, lessonKey: l.lessonKey, kind: "libras", via: "lesson-record" };
  }
  const kind = classifyVideo(video.title, video.tab ?? null, video.durationS ?? null);
  const n = lessonNumberFromTitle(video.title);
  const lesson = n === null ? undefined : lessons.find((l) => l.number === n);
  if (!lesson) return { videoId: video.id, lessonKey: null, kind, via: "none" };
  return { videoId: video.id, lessonKey: lesson.lessonKey, kind, via: "title" };
}

/** Only these video kinds are ingested into the knowledge base. */
export function isIngestedKind(kind: VideoKind): kind is "edited" | "live" {
  return kind === "edited" || kind === "live";
}
