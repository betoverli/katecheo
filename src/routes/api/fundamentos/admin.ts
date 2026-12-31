/**
 * Admin-only Fundamentos endpoint (`Authorization: Bearer $CRON_SECRET`), used for the eval run
 * and operational checks on previews. Never exposed to the app.
 *   GET            → coverage stats + WebSub state
 *   POST {action:"ask", question, locale}   → grounded answer with debug info (no quota)
 *   POST {action:"sync"}                    → listAll re-sync + ingest new PDFs (bounded)
 *   POST {action:"chat", question, conversationId?, locale}  → same conversation path as the app
 *        (stored server-side under the fixed user "admin-eval", no quota, debug info)
 *   POST {action:"unanswered", days?, includeAdmin?, limit?}  → questions without an answer, grouped with counts
 *   GET  ?view=unanswered&days=30                             → same, as JSON
 *   POST {action:"conversation", conversationId} / {action:"conversations"} / {action:"delete", conversationId}
 *   POST {action:"quiz-generate", lessonKey, locale?} → generate + validate + store a lesson quiz (draft)
 */
import { createFileRoute } from "@tanstack/react-router";
import { getSql } from "@/lib/db";
import { askFundamentos } from "@/lib/fundamentos/ask.server";
import { runDailyMaintenance } from "@/lib/fundamentos/jobs.server";
import { coverageStats } from "@/lib/fundamentos/store.server";
import { isCronAuthorized } from "@/lib/fundamentos/websub.server";
import {
  converseForUser,
  fundamentosAskSchema,
  normalizeFundLocale,
} from "@/lib/native/api/v1-fundamentos.server";
import { listUnanswered, logUnanswered } from "@/lib/fundamentos/unanswered.server";
import { deleteConversation, findConversation, listConversations, loadTurns } from "@/lib/fundamentos/conversations.server";

/** Admin verification conversations never mix with real users. */
const ADMIN_USER = "admin-eval";

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" } });

export const Route = createFileRoute("/api/fundamentos/admin")({
  server: {
    handlers: {
      GET: async ({ request }) => {
        if (!isCronAuthorized(request)) return json({ ok: false, error: "unauthorized" }, 401);
        const sql = await getSql();
        const url = new URL(request.url);
        if (url.searchParams.get("view") === "unanswered") {
          const days = Number(url.searchParams.get("days") ?? "30") || 30;
          const includeAdmin = url.searchParams.get("includeAdmin") === "1";
          return json({ ok: true, ...(await listUnanswered(sql, { days, includeAdmin })) });
        }
        const stats = await coverageStats(sql);
        const websub = await sql`select topic, expires_at, last_verified_at, last_notified_at from fund_websub`;
        return json({ ok: true, stats, websub, vercelEnv: process.env.VERCEL_ENV ?? null });
      },
      POST: async ({ request }) => {
        if (!isCronAuthorized(request)) return json({ ok: false, error: "unauthorized" }, 401);
        let body: Record<string, unknown> = {};
        try {
          body = (await request.json()) as Record<string, unknown>;
        } catch {
          return json({ ok: false, error: "invalid_json" }, 400);
        }
        const sql = await getSql();
        try {
          if (body.action === "ask" && typeof body.question === "string" && body.question.trim()) {
            const started = Date.now();
            const result = await askFundamentos(sql, body.question, normalizeFundLocale(String(body.locale ?? "pt")), { debug: true });
            if (!result.covered) {
              await logUnanswered(sql, { question: body.question.trim(), result, userId: null, source: "admin" }).catch((e: unknown) =>
                console.error("[fundamentos/admin] unanswered log", e),
              );
            }
            return json({ ...result, latencyMs: Date.now() - started });
          }
          if (body.action === "chat") {
            const parsed = fundamentosAskSchema.safeParse({ question: body.question, locale: body.locale, conversationId: body.conversationId ?? null });
            if (!parsed.success) return json({ ok: false, error: "invalid_body" }, 400);
            const started = Date.now();
            const result = await converseForUser(sql, ADMIN_USER, parsed.data, { quota: false, debug: true });
            return json({ ...(result.body as object), latencyMs: Date.now() - started }, result.status);
          }
          if (body.action === "unanswered") {
            return json({
              ok: true,
              ...(await listUnanswered(sql, {
                days: typeof body.days === "number" ? body.days : undefined,
                includeAdmin: body.includeAdmin === true,
                limit: typeof body.limit === "number" ? body.limit : undefined,
              })),
            });
          }
          if (body.action === "conversations") {
            return json({ ok: true, conversations: await listConversations(sql, ADMIN_USER) });
          }
          if ((body.action === "conversation" || body.action === "delete") && typeof body.conversationId === "string") {
            if (body.action === "delete") return json({ ok: await deleteConversation(sql, ADMIN_USER, body.conversationId) });
            const conversation = await findConversation(sql, ADMIN_USER, body.conversationId);
            if (!conversation) return json({ ok: false, error: "conversation_not_found" }, 404);
            return json({ ok: true, conversation, turns: await loadTurns(sql, body.conversationId, 200) });
          }
          if (body.action === "sync") {
            return json({ ok: true, report: await runDailyMaintenance(sql, { callbackUrl: null, budgetMs: 120_000 }) });
          }
          if (body.action === "quiz-generate" && typeof body.lessonKey === "string") {
            // Ops trigger for quiz generation (the native GET also generates
            // lazily). Generates + validates + stores as draft; reports the
            // stored status/model without exposing the answer key beyond a count.
            const { generateLessonQuiz, readStoredQuiz } = await import("@/lib/fundamentos/quiz.server");
            const locale = normalizeFundLocale(String(body.locale ?? "pt"));
            const stored = (await readStoredQuiz(sql, body.lessonKey, locale)) ?? (await generateLessonQuiz(sql, body.lessonKey, locale));
            if (!stored) return json({ ok: false, error: "quiz_generation_failed" }, 502);
            return json({ ok: true, lessonKey: body.lessonKey, locale, status: stored.status, model: stored.model, questions: stored.questions.length });
          }
          return json({ ok: false, error: "unknown_action" }, 400);
        } catch (error) {
          console.error("[fundamentos/admin]", error);
          return json({ ok: false, error: (error as Error).message }, 500);
        }
      },
    },
  },
});
