/** KA-26: log of questions the assistant could not answer (content gaps), admin-only listing. */
import { createHmac } from "node:crypto";
import type { Sql } from "@/lib/db";
import type { FundAskResponse } from "./ask.server";

/** Keyed hash so repeated asks by one person can be counted without storing who asked. */
export function hashUserId(userId: string): string {
  const key = process.env.CRON_SECRET || "katecheo-fundamentos";
  return createHmac("sha256", key).update(`fund-user:${userId}`).digest("hex").slice(0, 16);
}

export async function logUnanswered(
  sql: Sql,
  input: { question: string; result: FundAskResponse; userId: string | null; source: "app" | "admin" },
): Promise<void> {
  const { result } = input;
  if (result.covered) return;
  const d = result.debug;
  await sql`
    insert into fund_unanswered (question, standalone, queries, reason, top_similarity, suggested_lessons, user_hash, locale, source)
    values (${input.question.slice(0, 600)}, ${result.standaloneQuestion}, ${(d?.queries ?? []).slice(0, 6)},
            ${d?.reason ?? null}, ${d?.topSimilarity ?? null}, ${result.suggestions.map((s) => s.lessonKey)},
            ${input.userId ? hashUserId(input.userId) : null}, ${result.locale}, ${input.source})`;
}

export type UnansweredGroup = {
  question: string;
  count: number;
  users: number;
  lastAt: string;
  reasons: string[];
  maxSimilarity: number | null;
  suggestedLessons: string[];
};

/** Grouped by normalized question (lowercase, trimmed punctuation), most asked first. */
export async function listUnanswered(
  sql: Sql,
  opts: { days?: number; includeAdmin?: boolean; limit?: number } = {},
): Promise<{ total: number; groups: UnansweredGroup[] }> {
  const days = Math.min(Math.max(opts.days ?? 30, 1), 365);
  const limit = Math.min(Math.max(opts.limit ?? 200, 1), 1000);
  const includeAdmin = opts.includeAdmin === true;
  const rows = await sql<{
    question: string; n: number; users: number; last_at: string | Date; reasons: string[] | null; max_sim: number | null; lessons: string[] | null;
  }>`
    select min(question) as question, count(distinct id)::int as n, count(distinct user_hash)::int as users,
           max(created_at) as last_at, array_agg(distinct reason) filter (where reason is not null) as reasons,
           max(top_similarity) as max_sim,
           (array_agg(distinct l) filter (where l is not null))[1:5] as lessons
    from fund_unanswered left join lateral unnest(suggested_lessons) as l on true
    where created_at > now() - make_interval(days => ${days}) and (${includeAdmin} or source = 'app')
    group by lower(trim(regexp_replace(question, '[[:punct:][:space:]]+', ' ', 'g')))
    order by n desc, max(created_at) desc
    limit ${limit}`;
  const totalRows = await sql<{ n: number }>`
    select count(*)::int as n from fund_unanswered
    where created_at > now() - make_interval(days => ${days}) and (${includeAdmin} or source = 'app')`;
  return {
    total: Number(totalRows[0]?.n ?? 0),
    groups: rows.map((r) => ({
      question: r.question,
      count: Number(r.n),
      users: Number(r.users),
      lastAt: new Date(r.last_at).toISOString(),
      reasons: r.reasons ?? [],
      maxSimilarity: r.max_sim === null ? null : Number(r.max_sim),
      suggestedLessons: r.lessons ?? [],
    })),
  };
}
