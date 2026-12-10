/** Pure WebSub helpers (signature check + Atom parsing). Unit-tested under node. */
import { createHmac, timingSafeEqual } from "node:crypto";
import { FUND_CHANNEL_ID } from "./catalog.ts";

export const FUND_WEBSUB_HUB = "https://pubsubhubbub.appspot.com/subscribe";
export const FUND_WEBSUB_TOPIC = `https://www.youtube.com/xml/feeds/videos.xml?channel_id=${FUND_CHANNEL_ID}`;
export const FUND_WEBSUB_LEASE_SECONDS = 10 * 24 * 3600;

export function safeEqual(a: string, b: string): boolean {
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

/** X-Hub-Signature: "sha1=<hex>" (hub may also send sha256/sha512 variants). */
export function verifyHubSignature(body: string, header: string | null, secret: string): boolean {
  if (!header) return false;
  const [algo, sig] = header.trim().split("=", 2);
  const alg = algo?.toLowerCase();
  if (!sig || !alg || !["sha1", "sha256", "sha512"].includes(alg)) return false;
  const expected = createHmac(alg, secret).update(body, "utf8").digest("hex");
  return safeEqual(expected, sig.toLowerCase());
}

export type FeedEntry = { videoId: string; title: string; channelId: string | null };

function decodeXml(s: string): string {
  return s
    .replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&#39;|&apos;/g, "'")
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
    .replace(/&amp;/g, "&");
}

/** Parse the Atom push body; deleted-entry notifications yield nothing. */
export function parseYoutubeFeed(xml: string): FeedEntry[] {
  const out: FeedEntry[] = [];
  for (const m of xml.matchAll(/<entry\b[\s\S]*?<\/entry>/g)) {
    const e = m[0];
    const id = e.match(/<yt:videoId>\s*([A-Za-z0-9_-]{11})\s*<\/yt:videoId>/)?.[1];
    if (!id) continue;
    const title = decodeXml(e.match(/<title[^>]*>([\s\S]*?)<\/title>/)?.[1]?.trim() ?? "");
    const channelId = e.match(/<yt:channelId>\s*([^<\s]+)\s*<\/yt:channelId>/)?.[1] ?? null;
    out.push({ videoId: id, title, channelId });
  }
  return out;
}

