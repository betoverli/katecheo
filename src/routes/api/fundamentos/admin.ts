/**
 * Admin-only Fundamentos endpoint (`Authorization: Bearer $CRON_SECRET`), used for the eval run
 * and operational checks on previews. Never exposed to the app.
 *   GET            → coverage stats + WebSub state
 *   POST {action:"ask", question, locale}   → grounded answer with debug info (no quota)
 *   POST {action:"sync"}                    → listAll re-sync + ingest new PDFs (bounded)
 */
import { createFileRoute } from "@tanstack/react-router";
import { getSql } from "@/lib/db";
import { askFundamentos } from "@/lib/fundamentos/ask.server";
import { runDailyMaintenance } from "@/lib/fundamentos/jobs.server";
import { coverageStats } from "@/lib/fundamentos/store.server";
import { isCronAuthorized } from "@/lib/fundamentos/websub.server";
import { normalizeFundLocale } from "@/lib/native/api/v1-fundamentos.server";

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" } });

export const Route = createFileRoute("/api/fundamentos/admin")({
  server: {
    handlers: {
      GET: async ({ request }) => {
        if (!isCronAuthorized(request)) return json({ ok: false, error: "unauthorized" }, 401);
        const sql = await getSql();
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
            return json({ ...result, latencyMs: Date.now() - started });
          }
          if (body.action === "sync") {
            return json({ ok: true, report: await runDailyMaintenance(sql, { callbackUrl: null, budgetMs: 120_000 }) });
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
