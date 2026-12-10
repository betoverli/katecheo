/**
 * YouTube push notifications (WebSub / PubSubHubbub) for the Fundamentos channel.
 * Topic: the channel's Atom feed. Hub: pubsubhubbub.appspot.com. Lease renewed by the daily cron.
 * The HMAC secret is derived from CRON_SECRET so no extra secret has to be managed.
 */
import { createHmac } from "node:crypto";
import type { Sql } from "@/lib/db";
import { FUND_WEBSUB_HUB, FUND_WEBSUB_LEASE_SECONDS, FUND_WEBSUB_TOPIC, parseYoutubeFeed, safeEqual, verifyHubSignature } from "./websub-feed";

export { FUND_WEBSUB_TOPIC, parseYoutubeFeed, verifyHubSignature };


export function cronSecret(): string | null {
  const s = process.env.CRON_SECRET?.trim();
  return s && s.length >= 16 ? s : null;
}

export function websubSecret(): string | null {
  const base = cronSecret();
  return base ? createHmac("sha256", base).update("fundamentos-websub-v1").digest("hex") : null;
}

/** `Authorization: Bearer <CRON_SECRET>` (what Vercel Cron sends). */
export function isCronAuthorized(request: Request): boolean {
  const secret = cronSecret();
  if (!secret) return false;
  const header = request.headers.get("authorization")?.trim() ?? "";
  const token = header.replace(/^Bearer\s+/i, "");
  return !!token && token !== header && safeEqual(token, secret);
}

export async function requestSubscription(sql: Sql, callback: string, fetchImpl: typeof fetch = fetch): Promise<{ status: number }> {
  const secret = websubSecret();
  if (!secret) throw new Error("CRON_SECRET missing");
  const body = new URLSearchParams({
    "hub.mode": "subscribe",
    "hub.topic": FUND_WEBSUB_TOPIC,
    "hub.callback": callback,
    "hub.verify": "async",
    "hub.secret": secret,
    "hub.lease_seconds": String(FUND_WEBSUB_LEASE_SECONDS),
  });
  const res = await fetchImpl(FUND_WEBSUB_HUB, { method: "POST", body, headers: { "content-type": "application/x-www-form-urlencoded" } });
  await sql`
    insert into fund_websub (topic, callback, last_requested_at)
    values (${FUND_WEBSUB_TOPIC}, ${callback}, now())
    on conflict (topic) do update set callback = excluded.callback, last_requested_at = now()`;
  return { status: res.status };
}

/** Hub verification GET. Returns the challenge to echo, or null to reject. */
export async function handleVerification(sql: Sql, url: URL): Promise<string | null> {
  const mode = url.searchParams.get("hub.mode");
  const topic = url.searchParams.get("hub.topic");
  const challenge = url.searchParams.get("hub.challenge");
  if (!challenge || topic !== FUND_WEBSUB_TOPIC) return null;
  if (mode === "subscribe") {
    const lease = Number(url.searchParams.get("hub.lease_seconds")) || FUND_WEBSUB_LEASE_SECONDS;
    await sql`
      insert into fund_websub (topic, callback, lease_seconds, expires_at, last_verified_at)
      values (${FUND_WEBSUB_TOPIC}, ${`${url.origin}${url.pathname}`}, ${lease}, now() + make_interval(secs => ${lease}), now())
      on conflict (topic) do update set lease_seconds = excluded.lease_seconds,
        expires_at = excluded.expires_at, last_verified_at = now()`;
    return challenge;
  }
  if (mode === "unsubscribe") return challenge;
  return null;
}

export async function leaseNeedsRenewal(sql: Sql, withinSeconds = 3 * 24 * 3600): Promise<boolean> {
  const rows = await sql<{ expires_at: string | null; last_requested_at: string | null }>`
    select expires_at, last_requested_at from fund_websub where topic = ${FUND_WEBSUB_TOPIC}`;
  const row = rows[0];
  if (!row?.expires_at) return true;
  return new Date(row.expires_at).getTime() - Date.now() < withinSeconds * 1000;
}
