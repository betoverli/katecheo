/**
 * Ingestion orchestration (shared by the WebSub callback / cron on Vercel and the box script).
 * Idempotent: a source whose chunk text hash did not change is not re-embedded.
 */
import { createHash } from "node:crypto";
import type { Sql } from "@/lib/db";
import { fetchLessonCatalog, isIngestedKind, mapVideoToLesson, type FundLesson } from "./catalog";
import { chunkPdfPages, chunkTranscript, type CaptionSegment, type TextChunk } from "./chunk";
import { fundConfig } from "./config";
import { embedTexts } from "./embed.server";
import { writeLessonBlocks } from "./blocks-store.server";
import { fetchPdfBlocks, fetchPdfPages } from "./pdf.server";
import { markSource, replaceChunks, upsertLessons, upsertSource } from "./store.server";
import { CaptionsUnavailableError, fetchVideoCaptions } from "./youtube.server";

export type IngestResult = { sourceId: string; status: "ready" | "unchanged" | "pending" | "failed" | "no_captions"; chunks: number; tokens: number; error?: string };

function hashChunks(chunks: TextChunk[]): string {
  const h = createHash("sha256");
  for (const c of chunks) h.update(`${c.page ?? ""}|${c.tStart ?? ""}|${c.body}\n`);
  return h.digest("hex");
}

function lessonLabel(l: Pick<FundLesson, "number" | "title">): string {
  return l.number !== null ? `Lição ${l.number} — ${l.title}` : l.title;
}

const KIND_LABEL = { pdf: "apostila (PDF)", edited: "vídeo editado", live: "live" } as const;

async function storeChunks(sql: Sql, sourceId: string, lessonKey: string, chunks: TextChunk[], current: string | null, status: string, force: boolean): Promise<IngestResult> {
  const hash = hashChunks(chunks);
  if (!force && status === "ready" && current === hash) return { sourceId, status: "unchanged", chunks: chunks.length, tokens: 0 };
  if (!chunks.length) {
    await markSource(sql, sourceId, "failed", "no text");
    return { sourceId, status: "failed", chunks: 0, tokens: 0, error: "no text" };
  }
  const { embeddings, tokens } = await embedTexts(chunks.map((c) => c.body));
  await replaceChunks(sql, sourceId, lessonKey, chunks, embeddings, hash);
  return { sourceId, status: "ready", chunks: chunks.length, tokens };
}

export async function ingestPdf(
  sql: Sql,
  lesson: FundLesson,
  opts: { pages?: string[]; force?: boolean } = {},
): Promise<IngestResult> {
  if (!lesson.pdfUrl) return { sourceId: `pdf:${lesson.lessonKey}`, status: "failed", chunks: 0, tokens: 0, error: "no pdf" };
  const sourceId = `pdf:${lesson.lessonKey}`;
  const src = await upsertSource(sql, { id: sourceId, lessonKey: lesson.lessonKey, kind: "pdf", url: lesson.pdfUrl, title: lesson.title });
  try {
    const pages = opts.pages ?? (await fetchPdfPages(lesson.pdfUrl)).pages;
    const chunks = chunkPdfPages(pages, `${lessonLabel(lesson)} · ${KIND_LABEL.pdf}`);
    const result = await storeChunks(sql, sourceId, lesson.lessonKey, chunks, src.contentHash, src.status, !!opts.force);
    // Reader blocks from the PDF's own typography (the formatting source of
    // truth), refreshed with the ingest. Best-effort: the lesson endpoint
    // extracts on demand if this ever fails.
    if (!opts.pages && result.status !== "failed") {
      try {
        const extracted = await fetchPdfBlocks(lesson.pdfUrl);
        // Not persisted when incomplete (an image could not be hosted
        // yet) — the endpoint re-extracts until the pictures land.
        if (extracted.blocks.length && extracted.complete) {
          await writeLessonBlocks(sql, lesson.lessonKey, lesson.pdfUrl, extracted.pdfHash, extracted.blocks);
        }
      } catch (e) {
        console.error("[fundamentos] lesson blocks extract failed", lesson.lessonKey, e);
      }
    }
    return result;
  } catch (e) {
    await markSource(sql, sourceId, "failed", (e as Error).message);
    return { sourceId, status: "failed", chunks: 0, tokens: 0, error: (e as Error).message };
  }
}

export async function ingestVideo(
  sql: Sql,
  v: { videoId: string; lesson: Pick<FundLesson, "lessonKey" | "number" | "title">; kind: "edited" | "live"; title?: string | null; durationS?: number | null },
  opts: { segments?: CaptionSegment[]; force?: boolean } = {},
): Promise<IngestResult> {
  const sourceId = `yt:${v.videoId}`;
  const src = await upsertSource(sql, {
    id: sourceId,
    lessonKey: v.lesson.lessonKey,
    kind: v.kind,
    url: `https://www.youtube.com/watch?v=${v.videoId}`,
    videoId: v.videoId,
    title: v.title ?? null,
    durationS: v.durationS ?? null,
  });
  let segments = opts.segments;
  if (!segments) {
    try {
      const caps = await fetchVideoCaptions(v.videoId);
      segments = caps.segments;
      if (caps.durationS && !v.durationS) await sql`update fund_sources set duration_s = ${caps.durationS} where id = ${sourceId}`;
    } catch (e) {
      const err = e as Error;
      const retry = e instanceof CaptionsUnavailableError ? e.retryable : true;
      await markSource(sql, sourceId, retry ? "pending" : "no_captions", err.message);
      return { sourceId, status: retry ? "pending" : "no_captions", chunks: 0, tokens: 0, error: err.message };
    }
  }
  const chunks = chunkTranscript(segments, `${lessonLabel(v.lesson)} · ${KIND_LABEL[v.kind]}`);
  try {
    return await storeChunks(sql, sourceId, v.lesson.lessonKey, chunks, src.contentHash, src.status, !!opts.force);
  } catch (e) {
    await markSource(sql, sourceId, "failed", (e as Error).message);
    return { sourceId, status: "failed", chunks: 0, tokens: 0, error: (e as Error).message };
  }
}

/**
 * Re-sync lessons from the public listAll API: upsert lessons, register new PDF and
 * lesson-linked video sources as pending. Returns new/changed PDF lessons.
 */
export async function syncCatalog(sql: Sql, fetchImpl: typeof fetch = fetch): Promise<{ lessons: FundLesson[]; newPdfs: FundLesson[] }> {
  const lessons = await fetchLessonCatalog(fetchImpl);
  if (!lessons.length) throw new Error("listAll returned no lessons");
  const known = await sql<{ lesson_key: string; url: string; status: string }>`select lesson_key, url, status from fund_sources where kind = 'pdf'`;
  const knownMap = new Map(known.map((r) => [r.lesson_key, r]));
  await upsertLessons(sql, lessons);
  const newPdfs = lessons.filter((l) => l.pdfUrl && (knownMap.get(l.lessonKey)?.url !== l.pdfUrl || knownMap.get(l.lessonKey)?.status !== "ready"));
  return { lessons, newPdfs };
}

/** Handle one new/updated channel video (WebSub). Maps it to a lesson by the lesson record or "#NNN". */
export async function ingestChannelVideo(
  sql: Sql,
  video: { id: string; title: string },
  lessons: FundLesson[],
): Promise<{ mapping: ReturnType<typeof mapVideoToLesson>; result: IngestResult | null }> {
  let durationS: number | null = null;
  let segments: CaptionSegment[] | undefined;
  let title = video.title;
  let captionsError: CaptionsUnavailableError | null = null;
  try {
    const caps = await fetchVideoCaptions(video.id);
    durationS = caps.durationS;
    segments = caps.segments;
    title = caps.title ?? title;
  } catch (e) {
    captionsError = e instanceof CaptionsUnavailableError ? e : new CaptionsUnavailableError((e as Error).message, true);
  }
  const mapping = mapVideoToLesson({ id: video.id, title, tab: null, durationS }, lessons);
  if (!mapping.lessonKey || !isIngestedKind(mapping.kind)) return { mapping, result: null };
  const lesson = lessons.find((l) => l.lessonKey === mapping.lessonKey)!;
  if (!segments) {
    // Register the source so the box script / cron retries it.
    const sourceId = `yt:${video.id}`;
    await upsertSource(sql, { id: sourceId, lessonKey: lesson.lessonKey, kind: mapping.kind, url: `https://www.youtube.com/watch?v=${video.id}`, videoId: video.id, title, durationS });
    await markSource(sql, sourceId, "pending", captionsError?.message ?? "captions not fetched");
    return { mapping, result: { sourceId, status: "pending", chunks: 0, tokens: 0, error: captionsError?.message } };
  }
  const result = await ingestVideo(sql, { videoId: video.id, lesson, kind: mapping.kind, title, durationS }, { segments });
  return { mapping, result };
}

/** Retry pending sources (PDFs via unpdf, videos via InnerTube) within a time budget. */
export async function processPending(sql: Sql, opts: { limit?: number; budgetMs?: number } = {}): Promise<IngestResult[]> {
  const started = Date.now();
  const rows = await sql<{ id: string; lesson_key: string; kind: "pdf" | "edited" | "live"; video_id: string | null; title: string | null; duration_s: number | null; number: number | null; ltitle: string; pdf_url: string | null }>`
    select s.id, s.lesson_key, s.kind, s.video_id, s.title, s.duration_s, l.number, l.title as ltitle, l.pdf_url
    from fund_sources s join fund_lessons l on l.lesson_key = s.lesson_key
    where s.status = 'pending' and s.kind = any(${fundConfig.sourceKinds}) order by s.created_at limit ${opts.limit ?? 5}`;
  const out: IngestResult[] = [];
  for (const r of rows) {
    if (opts.budgetMs && Date.now() - started > opts.budgetMs) break;
    const lesson = { lessonKey: r.lesson_key, number: r.number, title: r.ltitle };
    if (r.kind === "pdf") {
      out.push(
        await ingestPdf(sql, {
          ...lesson,
          slug: null, cycleNumber: null, cycleTitle: null, author: null, pageUrl: null, apiId: null,
          pdfUrl: r.pdf_url, editedVideoIds: [], liveVideoIds: [], signVideoIds: [],
        }),
      );
    } else if (r.video_id) {
      out.push(await ingestVideo(sql, { videoId: r.video_id, lesson, kind: r.kind, title: r.title, durationS: r.duration_s }));
    }
  }
  return out;
}
