/**
 * Daily Fundamentos maintenance (Vercel Cron, `Authorization: Bearer $CRON_SECRET`):
 * WebSub lease renewal (production only), listAll re-sync for new PDFs, retry pending sources.
 */
import { createFileRoute } from "@tanstack/react-router";
import { getSql } from "@/lib/db";
import { runDailyMaintenance } from "@/lib/fundamentos/jobs.server";
import { isCronAuthorized } from "@/lib/fundamentos/websub.server";
import { publicBaseUrl } from "@/lib/site";

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" } });

export const Route = createFileRoute("/api/fundamentos/cron")({
  server: {
    handlers: {
      GET: async ({ request }) => {
        if (!isCronAuthorized(request)) return json({ ok: false, error: "unauthorized" }, 401);
        const isProd = process.env.VERCEL_ENV === "production";
        try {
          const report = await runDailyMaintenance(await getSql(), {
            callbackUrl: isProd ? `${publicBaseUrl()}/api/fundamentos/websub` : null,
          });
          return json({ ok: true, report });
        } catch (error) {
          console.error("[fundamentos/cron]", error);
          return json({ ok: false, error: (error as Error).message }, 500);
        }
      },
    },
  },
});
