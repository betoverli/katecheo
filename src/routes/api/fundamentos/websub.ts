/**
 * YouTube WebSub callback for the Fundamentos channel (event-driven ingestion of new videos).
 * GET  = hub verification (echo hub.challenge). POST = Atom push, HMAC-verified (X-Hub-Signature).
 */
import { createFileRoute } from "@tanstack/react-router";
import { getSql } from "@/lib/db";
import { handleFeedNotification } from "@/lib/fundamentos/jobs.server";
import { handleVerification, verifyHubSignature, websubSecret } from "@/lib/fundamentos/websub.server";

const text = (body: string, status = 200) =>
  new Response(body, { status, headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" } });

export const Route = createFileRoute("/api/fundamentos/websub")({
  server: {
    handlers: {
      GET: async ({ request }) => {
        const challenge = await handleVerification(await getSql(), new URL(request.url));
        return challenge ? text(challenge) : text("not found", 404);
      },
      POST: async ({ request }) => {
        const secret = websubSecret();
        const body = await request.text();
        if (!secret || !verifyHubSignature(body, request.headers.get("x-hub-signature"), secret)) {
          // Per WebSub spec: acknowledge with 2xx but ignore unauthenticated content.
          return text("ignored", 202);
        }
        try {
          const result = await handleFeedNotification(await getSql(), body);
          console.info("[fundamentos/websub]", JSON.stringify(result));
        } catch (error) {
          console.error("[fundamentos/websub]", error);
        }
        return text("ok", 200);
      },
    },
  },
});
