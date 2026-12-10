/** KA-26: per-user Fundamentos conversations (follow-up context + history). */
import { randomUUID } from "node:crypto";
import type { Sql } from "@/lib/db";
import type { FundAskResponse } from "./ask.server";
import { pairMessages, type FundMessageRow, type PairedTurn } from "./conversation";

export type FundConversationSummary = { id: string; title: string; locale: string | null; createdAt: string; updatedAt: string };

type ConvRow = { id: string; title: string; locale: string | null; created_at: string | Date; updated_at: string | Date };

const toSummary = (r: ConvRow): FundConversationSummary => ({
  id: r.id,
  title: r.title,
  locale: r.locale,
  createdAt: new Date(r.created_at).toISOString(),
  updatedAt: new Date(r.updated_at).toISOString(),
});

export async function findConversation(sql: Sql, userId: string, id: string): Promise<FundConversationSummary | null> {
  const rows = await sql<ConvRow>`
    select id, title, locale, created_at, updated_at from fund_conversations where id = ${id} and user_id = ${userId}`;
  return rows[0] ? toSummary(rows[0]) : null;
}

export async function createConversation(sql: Sql, userId: string, title: string, locale: string): Promise<FundConversationSummary> {
  const id = randomUUID();
  const rows = await sql<ConvRow>`
    insert into fund_conversations (id, user_id, title, locale) values (${id}, ${userId}, ${title}, ${locale})
    returning id, title, locale, created_at, updated_at`;
  return toSummary(rows[0]);
}

export async function loadTurns(sql: Sql, conversationId: string, limit = 40): Promise<PairedTurn[]> {
  const rows = await sql<FundMessageRow>`
    select role, content, standalone, payload, created_at from (
      select id, role, content, standalone, payload, created_at from fund_messages
      where conversation_id = ${conversationId} order by id desc limit ${limit * 2}
    ) m order by id asc`;
  return pairMessages(rows);
}

export async function appendTurn(sql: Sql, conversationId: string, question: string, result: FundAskResponse): Promise<void> {
  const payload = JSON.stringify({
    covered: result.covered,
    lessons: result.lessons,
    suggestions: result.suggestions,
    bibleRefs: result.bibleRefs,
    locale: result.locale,
  });
  await sql`
    insert into fund_messages (conversation_id, role, content, standalone)
    values (${conversationId}, 'user', ${question}, ${result.standaloneQuestion})`;
  await sql`
    insert into fund_messages (conversation_id, role, content, payload)
    values (${conversationId}, 'assistant', ${result.answer}, ${payload}::jsonb)`;
  await sql`update fund_conversations set updated_at = now() where id = ${conversationId}`;
}

export async function listConversations(sql: Sql, userId: string, limit = 100): Promise<FundConversationSummary[]> {
  const rows = await sql<ConvRow>`
    select id, title, locale, created_at, updated_at from fund_conversations
    where user_id = ${userId} order by updated_at desc limit ${limit}`;
  return rows.map(toSummary);
}

export async function deleteConversation(sql: Sql, userId: string, id: string): Promise<boolean> {
  const rows = await sql<{ id: string }>`
    delete from fund_conversations where id = ${id} and user_id = ${userId} returning id`;
  return rows.length > 0;
}
