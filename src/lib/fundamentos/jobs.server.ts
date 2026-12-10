/** Jobs shared by the WebSub callback, the daily cron and the admin route. */
import type { Sql } from "@/lib/db";
import { fetchLessonCatalog, type FundLesson } from "./catalog";
import { ingestChannelVideo, ingestPdf, processPending, syncCatalog } from "./ingest.server";
import { FUND_CHANNEL_ID } from "./catalog";
import { fundConfig } from "./config";
import { leaseNeedsRenewal, parseYoutubeFeed, requestSubscription } from "./websub.server";

export async function handleFeedNotification(sql: Sql, xml: string, budgetMs = 45_000) {
  const started = Date.now();
  const entries = parseYoutubeFeed(xml).filter((e) => !e.channelId || e.channelId === FUND_CHANNEL_ID);
  await sql`update fund_websub set last_notified_at = now()`;
  if (!entries.length) return { entries: 0, results: [] as unknown[] };
  // New lesson videos usually come with a new lesson record (and PDF) in listAll.
  let lessons: FundLesson[];
  try {
    const synced = await syncCatalog(sql);
    lessons = synced.lessons;
    for (const l of synced.newPdfs.slice(0, 2)) {
      if (Date.now() - started > budgetMs / 2) break;
      await ingestPdf(sql, l);
    }
  } catch {
    lessons = await fetchLessonCatalog().catch(() => []);
  }
  const results = [];
  for (const e of entries) {
    if (!fundConfig.videosEnabled) {
      // v1 answers from PDFs only: log the push, keep the new lesson PDF sync above.
      await sql`insert into fund_events (video_id, title, status, detail) values (${e.videoId}, ${e.title}, 'skipped', 'videos disabled (FUNDAMENTOS_SOURCE_KINDS)')`;
      results.push({ videoId: e.videoId, status: "skipped_videos_disabled" });
      continue;
    }
    const already = await sql<{ n: number }>`
      select count(*)::int as n from fund_sources where id = ${`yt:${e.videoId}`} and status = 'ready'`;
    if (Number(already[0]?.n ?? 0) > 0) {
      results.push({ videoId: e.videoId, status: "already_ready" });
      continue;
    }
    if (Date.now() - started > budgetMs) {
      await sql`insert into fund_events (video_id, title, status, detail) values (${e.videoId}, ${e.title}, 'pending', 'budget')`;
      results.push({ videoId: e.videoId, status: "deferred" });
      continue;
    }
    const { mapping, result } = await ingestChannelVideo(sql, { id: e.videoId, title: e.title }, lessons);
    const status = !mapping.lessonKey ? "pending" : result ? (result.status === "ready" || result.status === "unchanged" ? "ingested" : result.status) : "skipped";
    const detail = !mapping.lessonKey ? "unmapped (waiting for lesson record)" : `${mapping.kind} via ${mapping.via}${result?.error ? `: ${result.error}` : ""}`;
    await sql`insert into fund_events (video_id, title, status, detail) values (${e.videoId}, ${e.title}, ${status}, ${detail.slice(0, 500)})`;
    results.push({ videoId: e.videoId, status, kind: mapping.kind, lessonKey: mapping.lessonKey });
  }
  return { entries: entries.length, results };
}

/** Daily: renew WebSub lease (production only), re-sync listAll (new PDFs), retry pending/unmapped. */
export async function runDailyMaintenance(sql: Sql, opts: { callbackUrl: string | null; budgetMs?: number }) {
  const started = Date.now();
  const budget = opts.budgetMs ?? 240_000;
  const report: Record<string, unknown> = {};
  if (opts.callbackUrl && (await leaseNeedsRenewal(sql))) {
    report.websub = await requestSubscription(sql, opts.callbackUrl).catch((e: Error) => ({ error: e.message }));
  }
  const synced = await syncCatalog(sql);
  report.lessons = synced.lessons.length;
  const pdfResults = [];
  for (const l of synced.newPdfs) {
    if (Date.now() - started > budget / 2) break;
    pdfResults.push(await ingestPdf(sql, l));
  }
  report.pdfs = pdfResults.map((r) => ({ id: r.sourceId, status: r.status, chunks: r.chunks }));
  // Unmapped videos from recent notifications: try to map again now that the catalog is fresh.
  const unmapped = await sql<{ video_id: string; title: string }>`
    select distinct on (video_id) video_id, title from fund_events
    where status = 'pending' and received_at > now() - interval '14 days' and video_id is not null
    order by video_id, received_at desc limit 5`;
  const retried = [];
  for (const u of fundConfig.videosEnabled ? unmapped : []) {
    if (Date.now() - started > budget * 0.75) break;
    const { mapping, result } = await ingestChannelVideo(sql, { id: u.video_id, title: u.title }, synced.lessons);
    if (mapping.lessonKey) await sql`update fund_events set status = ${result?.status ?? "skipped"} where video_id = ${u.video_id} and status = 'pending'`;
    retried.push({ videoId: u.video_id, lessonKey: mapping.lessonKey, status: result?.status ?? "skipped" });
  }
  report.retriedEvents = retried;
  const remaining = Math.max(10_000, budget - (Date.now() - started));
  report.pending = (await processPending(sql, { limit: 6, budgetMs: remaining })).map((r) => ({ id: r.sourceId, status: r.status }));
  return report;
}
