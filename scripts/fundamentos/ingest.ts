/**
 * Box/CI ingestion for the Fundamentos knowledge base (resumable, idempotent).
 * Run from the repo root with Bun (resolves "@/..." from tsconfig):
 *
 *   set -a && . <gitignored env file with DATABASE_URL + VERCEL_OIDC_TOKEN|AI_GATEWAY_API_KEY> && set +a
 *   bun scripts/fundamentos/ingest.ts --data <dir> [--migrate] [--catalog-only] [--pdfs] [--videos] [--innertube N] [--stats]
 *
 * --catalog-only: just sync the lesson catalog (KA-27 browse fields) from listAll and stop.
 *
 * --data dir expects: catalog.json (lessons + mapped videos), pdf/<n>.pdf, transcripts/<id>.<lang>.json3
 * Uses Neon's serverless driver over WebSocket (443) so it works where TCP 5432 is blocked.
 * Never prints connection strings or tokens.
 */
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { Pool } from "@neondatabase/serverless";
import type { Sql } from "@/lib/db";
import { fetchLessonCatalog, type FundLesson } from "@/lib/fundamentos/catalog";
import { parseJson3 } from "@/lib/fundamentos/chunk";
import { ingestPdf, ingestVideo } from "@/lib/fundamentos/ingest.server";
import { coverageStats, upsertLessons, upsertSource } from "@/lib/fundamentos/store.server";

const args = process.argv.slice(2);
const flag = (n: string) => args.includes(n);
const opt = (n: string) => {
  const i = args.indexOf(n);
  return i >= 0 ? args[i + 1] : undefined;
};
const dataDir = opt("--data") ?? "/workspace/ka25-fundamentos";
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

if (!process.env.DATABASE_URL) throw new Error("DATABASE_URL not set (load the gitignored env file)");
const pool = new Pool({ connectionString: process.env.DATABASE_URL, max: 3 });
const sql: Sql = Object.assign(
  async (strings: TemplateStringsArray, ...values: unknown[]) => {
    let text = strings[0];
    for (let i = 0; i < values.length; i += 1) text += `$${i + 1}${strings[i + 1]}`;
    return (await pool.query(text, values)).rows;
  },
  { query: async (text: string, params?: unknown[]) => (await pool.query(text, params ?? [])).rows },
) as Sql;

async function migrate() {
  const name = "0031_fundamentos.sql";
  await sql`create table if not exists _migrations (name text primary key, applied_at timestamptz not null default now())`;
  const done = await sql<{ name: string }>`select name from _migrations where name = ${name}`;
  if (done.length) return console.log(`migration ${name}: already applied`);
  const client = await pool.connect();
  try {
    await client.query("begin");
    await client.query(readFileSync(join(process.cwd(), "migrations", name), "utf8"));
    await client.query("insert into _migrations (name) values ($1)", [name]);
    await client.query("commit");
    console.log(`migration ${name}: applied`);
  } catch (e) {
    await client.query("rollback");
    throw e;
  } finally {
    client.release();
  }
}

type CatalogVideo = { id: string; tab: string; title: string; duration: number | null; lesson: number | string | null; kind: string };

function pdfPages(file: string): string[] {
  const out = execFileSync("pdftotext", ["-enc", "UTF-8", file, "-"], { maxBuffer: 64 * 1024 * 1024 }).toString("utf8");
  const pages = out.split("\f");
  if (pages.length && !pages[pages.length - 1].trim()) pages.pop();
  return pages;
}

function transcriptFile(id: string): string | null {
  const dir = join(dataDir, "transcripts");
  if (!existsSync(dir)) return null;
  const files = readdirSync(dir).filter((f) => f.startsWith(`${id}.`) && f.endsWith(".json3"));
  // Prefer plain "pt" (Portuguese ASR/manual) over "pt-orig" duplicates.
  const pick = files.find((f) => f === `${id}.pt.json3`) ?? files.find((f) => f.includes(".pt")) ?? null;
  return pick ? join(dir, pick) : null;
}

async function main() {
  if (flag("--migrate")) await migrate();
  const lessons: FundLesson[] = await fetchLessonCatalog();
  console.log(`lessons from listAll: ${lessons.length}`);
  await upsertLessons(sql, lessons);
  // KA-27 browse metadata (description, cover, hosted teacher photo, Spotify, cycle order).
  const withAvatar = lessons.filter((l) => l.authorAvatarUrl).length;
  const unmatched = [...new Set(lessons.filter((l) => l.author && !l.authorAvatarUrl).map((l) => l.author))];
  console.log(`catalog: ${lessons.filter((l) => l.description).length} descriptions, ${lessons.filter((l) => l.thumbUrl).length} covers, ${withAvatar} teacher photos`);
  if (unmatched.length) console.log(`teachers without a hosted photo: ${unmatched.join(", ")}`);
  if (flag("--catalog-only")) {
    await pool.end();
    return;
  }
  const byNumber = new Map(lessons.filter((l) => l.number !== null).map((l) => [l.number!, l]));
  let tokens = 0;

  if (flag("--pdfs")) {
    let ready = 0, unchanged = 0, failed = 0, chunks = 0;
    for (const l of lessons) {
      if (!l.pdfUrl) continue;
      const file = l.number !== null ? join(dataDir, "pdf", `${l.number}.pdf`) : "";
      const pages = file && existsSync(file) ? pdfPages(file) : undefined;
      const r = await ingestPdf(sql, l, { pages, force: flag("--force") });
      tokens += r.tokens;
      chunks += r.chunks;
      if (r.status === "ready") ready++;
      else if (r.status === "unchanged") unchanged++;
      else failed++;
      if (r.status === "failed") console.log(`pdf ${l.lessonKey} failed: ${r.error}`);
      if ((ready + unchanged + failed) % 20 === 0) console.log(`pdfs: ${ready} ready, ${unchanged} unchanged, ${failed} failed`);
    }
    console.log(`PDFs done: ${ready} ready, ${unchanged} unchanged, ${failed} failed, ${chunks} chunks, ~${tokens} embed tokens`);
  }

  if (flag("--videos")) {
    const catalog = JSON.parse(readFileSync(join(dataDir, "data", "catalog.json"), "utf8")) as { videos: CatalogVideo[] };
    const videos = catalog.videos.filter((v) => (flag("--edited-only") ? v.kind === "edited" : v.kind === "edited" || v.kind === "live") && typeof v.lesson === "number" && byNumber.has(v.lesson));
    // Edited first (richest per minute), newest lessons first.
    videos.sort((a, b) => (a.kind === b.kind ? Number(b.lesson) - Number(a.lesson) : a.kind === "edited" ? -1 : 1));
    let innertubeBudget = Number(opt("--innertube") ?? 0);
    const counts: Record<string, number> = {};
    for (const v of videos) {
      const lesson = byNumber.get(v.lesson as number)!;
      const kind = v.kind as "edited" | "live";
      const file = transcriptFile(v.id);
      const existing = await sql<{ status: string }>`select status from fund_sources where id = ${`yt:${v.id}`}`;
      if (existing[0]?.status === "ready" && !flag("--force")) {
        counts.already = (counts.already ?? 0) + 1;
        continue;
      }
      if (file) {
        const segments = parseJson3(JSON.parse(readFileSync(file, "utf8")));
        let r: Awaited<ReturnType<typeof ingestVideo>> | undefined;
        for (let attempt = 1; attempt <= 3 && !r; attempt++) {
          try {
            r = await Promise.race([
              ingestVideo(sql, { videoId: v.id, lesson, kind, title: v.title, durationS: v.duration }, { segments }),
              sleep(120_000).then(() => { throw new Error("timeout 120s"); }),
            ]);
          } catch (e) {
            console.log(`video ${v.id} L${v.lesson} attempt ${attempt} failed: ${(e as Error).message.slice(0, 120)}`);
            await sleep(10_000 * attempt);
          }
        }
        if (!r) { counts["file:timeout"] = (counts["file:timeout"] ?? 0) + 1; continue; }
        tokens += r.tokens;
        counts[`file:${r.status}`] = (counts[`file:${r.status}`] ?? 0) + 1;
        console.log(`video ${v.id} L${v.lesson} ${kind}: ${r.status} ${r.chunks} chunks${r.error ? ` (${r.error.slice(0, 100)})` : ""}`);
        continue;
      }
      if (innertubeBudget > 0) {
        innertubeBudget--;
        const r = await ingestVideo(sql, { videoId: v.id, lesson, kind, title: v.title, durationS: v.duration });
        tokens += r.tokens;
        counts[`innertube:${r.status}`] = (counts[`innertube:${r.status}`] ?? 0) + 1;
        console.log(`innertube ${v.id} L${v.lesson} ${kind}: ${r.status}${r.error ? ` (${r.error})` : ""} ${r.chunks} chunks`);
        await sleep(15_000 + Math.random() * 15_000);
        continue;
      }
      await upsertSource(sql, { id: `yt:${v.id}`, lessonKey: lesson.lessonKey, kind, url: `https://www.youtube.com/watch?v=${v.id}`, videoId: v.id, title: v.title, durationS: v.duration });
      counts.registered = (counts.registered ?? 0) + 1;
    }
    console.log(`videos: ${JSON.stringify(counts)}, ~${tokens} embed tokens total`);
  }

  console.log(JSON.stringify(await coverageStats(sql), null, 1));
  await pool.end();
}

main().catch(async (e) => {
  console.error((e as Error).message);
  await pool.end().catch(() => {});
  process.exit(1);
});
