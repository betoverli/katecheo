/** Database access for the Fundamentos knowledge base. Takes any `Sql` (Neon pool, PGLite, box adapter). */
import type { Sql } from "@/lib/db";
import type { FundLesson } from "./catalog";
import type { TextChunk } from "./chunk";
import type { SourceKind } from "./grounding";

export function toVectorLiteral(v: number[]): string {
  return `[${v.map((x) => (Number.isFinite(x) ? Number(x.toFixed(6)) : 0)).join(",")}]`;
}

/**
 * Cached per Sql instance: the schema does not change while a process is running,
 * and the ask path used to pay this information_schema round trip on every
 * question (twice when live dedup applied). A failed check is evicted so the
 * next call retries instead of pinning the failure.
 */
const vectorColumnBySql = new WeakMap<object, Promise<boolean>>();

export function hasVectorColumn(sql: Sql): Promise<boolean> {
  const cached = vectorColumnBySql.get(sql);
  if (cached) return cached;
  const pending = (async () => {
    const rows = await sql<{ n: number }>`
      select count(*)::int as n from information_schema.columns
      where table_name = 'fund_chunks' and column_name = 'embedding'`;
    return Number(rows[0]?.n ?? 0) > 0;
  })().catch((error: unknown) => {
    vectorColumnBySql.delete(sql);
    throw error;
  });
  vectorColumnBySql.set(sql, pending);
  return pending;
}

export async function upsertLessons(sql: Sql, lessons: FundLesson[]): Promise<number> {
  let n = 0;
  let enriched = true;
  for (const l of lessons) {
    if (enriched) {
      try {
        await upsertLessonEnriched(sql, l);
        n += 1;
        continue;
      } catch (error) {
        // Database without migration 0034 yet: keep syncing the original columns.
        if (!isUndefinedColumn(error)) throw error;
        enriched = false;
      }
    }
    await sql`
      insert into fund_lessons (lesson_key, number, title, slug, cycle_number, cycle_title, author, pdf_url, page_url, api_id, updated_at)
      values (${l.lessonKey}, ${l.number}, ${l.title}, ${l.slug}, ${l.cycleNumber}, ${l.cycleTitle}, ${l.author}, ${l.pdfUrl}, ${l.pageUrl}, ${l.apiId}, now())
      on conflict (lesson_key) do update set
        number = excluded.number, title = excluded.title, slug = excluded.slug,
        cycle_number = excluded.cycle_number, cycle_title = excluded.cycle_title, author = excluded.author,
        pdf_url = excluded.pdf_url, page_url = excluded.page_url, api_id = excluded.api_id, updated_at = now()`;
    n += 1;
  }
  return n;
}

async function upsertLessonEnriched(sql: Sql, l: FundLesson): Promise<void> {
  await sql`
      insert into fund_lessons (lesson_key, number, title, slug, cycle_number, cycle_title, author, pdf_url, page_url, api_id,
                                description, thumb_url, author_avatar_url, spotify_url, published_at, cycle_order, updated_at)
      values (${l.lessonKey}, ${l.number}, ${l.title}, ${l.slug}, ${l.cycleNumber}, ${l.cycleTitle}, ${l.author}, ${l.pdfUrl}, ${l.pageUrl}, ${l.apiId},
              ${l.description ?? null}, ${l.thumbUrl ?? null}, ${l.authorAvatarUrl ?? null}, ${l.spotifyUrl ?? null}, ${l.publishedAt ?? null},
              ${l.cycleOrder ?? null}, now())
      on conflict (lesson_key) do update set
        number = excluded.number, title = excluded.title, slug = excluded.slug,
        cycle_number = excluded.cycle_number, cycle_title = excluded.cycle_title, author = excluded.author,
        pdf_url = excluded.pdf_url, page_url = excluded.page_url, api_id = excluded.api_id,
        description = excluded.description, thumb_url = excluded.thumb_url, author_avatar_url = excluded.author_avatar_url,
        spotify_url = excluded.spotify_url, published_at = excluded.published_at, cycle_order = excluded.cycle_order,
        updated_at = now()`;
}

export async function upsertSource(
  sql: Sql,
  s: { id: string; lessonKey: string; kind: SourceKind; url: string; videoId?: string | null; title?: string | null; durationS?: number | null },
): Promise<{ status: string; contentHash: string | null }> {
  const rows = await sql<{ status: string; content_hash: string | null }>`
    insert into fund_sources (id, lesson_key, kind, url, video_id, title, duration_s)
    values (${s.id}, ${s.lessonKey}, ${s.kind}, ${s.url}, ${s.videoId ?? null}, ${s.title ?? null}, ${s.durationS ?? null})
    on conflict (id) do update set
      lesson_key = excluded.lesson_key, kind = excluded.kind, url = excluded.url,
      title = coalesce(excluded.title, fund_sources.title), duration_s = coalesce(excluded.duration_s, fund_sources.duration_s)
    returning status, content_hash`;
  return { status: rows[0]?.status ?? "pending", contentHash: rows[0]?.content_hash ?? null };
}

export async function markSource(sql: Sql, id: string, status: "pending" | "failed" | "no_captions", error: string | null) {
  await sql`update fund_sources set status = ${status}, error = ${error ? error.slice(0, 500) : null} where id = ${id}`;
}

/** Replace a source's chunks atomically-enough (delete + insert) and mark it ready. */
export async function replaceChunks(
  sql: Sql,
  sourceId: string,
  lessonKey: string,
  chunks: TextChunk[],
  embeddings: number[][] | null,
  contentHash: string,
): Promise<void> {
  const withVec = embeddings !== null && (await hasVectorColumn(sql));
  await sql`delete from fund_chunks where source_id = ${sourceId}`;
  const BATCH = 20;
  for (let i = 0; i < chunks.length; i += BATCH) {
    const part = chunks.slice(i, i + BATCH);
    const values: unknown[] = [];
    const rows: string[] = [];
    part.forEach((c, j) => {
      const base = values.length;
      values.push(sourceId, lessonKey, c.ord, c.body, c.page ?? null, c.tStart ?? null, c.tEnd ?? null);
      const cols = [1, 2, 3, 4, 5, 6, 7].map((k) => `$${base + k}`);
      if (withVec) {
        values.push(toVectorLiteral(embeddings![i + j]));
        cols.push(`$${base + 8}::vector`);
      }
      rows.push(`(${cols.join(", ")})`);
    });
    const colList = `source_id, lesson_key, ord, body, page, t_start, t_end${withVec ? ", embedding" : ""}`;
    await sql.query(`insert into fund_chunks (${colList}) values ${rows.join(", ")}`, values);
  }
  await sql`
    update fund_sources set status = 'ready', error = null, chunk_count = ${chunks.length},
      content_hash = ${contentHash}, ingested_at = now()
    where id = ${sourceId}`;
}

export type LessonRow = {
  lesson_key: string;
  number: number | null;
  title: string;
  cycle_number: number | null;
  cycle_title: string | null;
  page_url: string | null;
  pdf_url: string | null;
};

export async function lessonsByKeys(sql: Sql, keys: string[]): Promise<Map<string, LessonRow>> {
  if (!keys.length) return new Map();
  const rows = await sql<LessonRow>`
    select lesson_key, number, title, cycle_number, cycle_title, page_url, pdf_url
    from fund_lessons where lesson_key = any(${keys})`;
  return new Map(rows.map((r) => [r.lesson_key, r]));
}

export type SourceRow = { id: string; lesson_key: string; kind: SourceKind; url: string; video_id: string | null };

export async function sourcesByIds(sql: Sql, ids: string[]): Promise<Map<string, SourceRow>> {
  if (!ids.length) return new Map();
  const rows = await sql<SourceRow>`select id, lesson_key, kind, url, video_id from fund_sources where id = any(${ids})`;
  return new Map(rows.map((r) => [r.id, r]));
}

export async function coverageStats(sql: Sql) {
  const lessons = await sql<{ n: number }>`select count(*)::int as n from fund_lessons`;
  const bySource = await sql<{ kind: string; status: string; n: number; chunks: number }>`
    select kind, status, count(*)::int as n, coalesce(sum(chunk_count), 0)::int as chunks
    from fund_sources group by kind, status order by kind, status`;
  const chunks = await sql<{ n: number }>`select count(*)::int as n from fund_chunks`;
  return { lessons: Number(lessons[0]?.n ?? 0), chunks: Number(chunks[0]?.n ?? 0), bySource };
}

/** KA-27 browse catalog rows (one per lesson + its edited/live video sources). */
export type CatalogLessonRow = {
  lesson_key: string;
  number: number | null;
  title: string;
  cycle_number: number | null;
  cycle_title: string | null;
  author: string | null;
  pdf_url: string | null;
  page_url: string | null;
  description: string | null;
  thumb_url: string | null;
  author_avatar_url: string | null;
  spotify_url: string | null;
  published_at: string | Date | null;
  cycle_order: number | null;
};

export type CatalogSourceRow = {
  lesson_key: string;
  kind: SourceKind;
  url: string;
  duration_s: number | null;
  status: string;
};

/**
 * Lessons + video sources for the browse catalog. Falls back to the pre-0034 columns when the
 * additive migration has not reached this database yet (new fields come back null).
 */
export async function catalogRows(sql: Sql): Promise<{ lessons: CatalogLessonRow[]; sources: CatalogSourceRow[] }> {
  let lessons: CatalogLessonRow[];
  try {
    lessons = await sql<CatalogLessonRow>`
      select lesson_key, number, title, cycle_number, cycle_title, author, pdf_url, page_url,
             description, thumb_url, author_avatar_url, spotify_url, published_at, cycle_order
      from fund_lessons`;
  } catch (error) {
    if (!isUndefinedColumn(error)) throw error;
    type Legacy = Omit<CatalogLessonRow, "description" | "thumb_url" | "author_avatar_url" | "spotify_url" | "published_at" | "cycle_order">;
    const legacy = await sql<Legacy>`
      select lesson_key, number, title, cycle_number, cycle_title, author, pdf_url, page_url from fund_lessons`;
    lessons = legacy.map((l) => ({
      ...l,
      description: null,
      thumb_url: null,
      author_avatar_url: null,
      spotify_url: null,
      published_at: null,
      cycle_order: null,
    }));
  }
  const sources = await sql<CatalogSourceRow>`
    select lesson_key, kind, url, duration_s, status from fund_sources where kind in ('edited', 'live')`;
  return { lessons, sources };
}

export function isUndefinedColumn(error: unknown): boolean {
  const e = error as { code?: string; message?: string } | null;
  return e?.code === "42703" || /column .* does not exist/i.test(String(e?.message ?? ""));
}
