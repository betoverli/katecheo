/**
 * Stored PDF-structured lesson blocks (fund_lesson_blocks, migration 0036).
 *
 * Extraction downloads and parses a ~1MB PDF, so the result is cached in
 * the database keyed by lesson, validated against the PDF URL and the
 * extractor version. A changed PDF (new URL) or a bumped
 * PDF_BLOCKS_VERSION regenerates on next read; ingest also refreshes.
 * Every function is best-effort about the table existing: before the
 * migration lands, reads miss and writes no-op, and the lesson endpoint
 * extracts on demand instead of failing.
 */
import type { Sql } from "@/lib/db";
import type { LessonBlock } from "./lesson-blocks";
import { PDF_BLOCKS_VERSION } from "./pdf-blocks";

function isUndefinedTable(error: unknown): boolean {
  const e = error as { code?: string; message?: string } | null;
  return e?.code === "42P01" || /relation .* does not exist/i.test(String(e?.message ?? ""));
}

export async function readLessonBlocks(
  sql: Sql,
  lessonKey: string,
  pdfUrl: string,
): Promise<LessonBlock[] | null> {
  try {
    const rows = await sql<{ blocks: LessonBlock[] }>`
      select blocks from fund_lesson_blocks
      where lesson_key = ${lessonKey} and pdf_url = ${pdfUrl}
        and extractor_version = ${PDF_BLOCKS_VERSION}`;
    const blocks = rows[0]?.blocks;
    return Array.isArray(blocks) && blocks.length ? blocks : null;
  } catch (error) {
    if (isUndefinedTable(error)) return null;
    throw error;
  }
}

export async function writeLessonBlocks(
  sql: Sql,
  lessonKey: string,
  pdfUrl: string,
  pdfHash: string,
  blocks: LessonBlock[],
): Promise<void> {
  try {
    await sql`
      insert into fund_lesson_blocks (lesson_key, pdf_url, pdf_hash, extractor_version, blocks, updated_at)
      values (${lessonKey}, ${pdfUrl}, ${pdfHash}, ${PDF_BLOCKS_VERSION}, ${JSON.stringify(blocks)}::jsonb, now())
      on conflict (lesson_key) do update set
        pdf_url = excluded.pdf_url, pdf_hash = excluded.pdf_hash,
        extractor_version = excluded.extractor_version, blocks = excluded.blocks,
        updated_at = now()`;
  } catch (error) {
    if (!isUndefinedTable(error)) throw error;
  }
}
