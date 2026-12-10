/**
 * Best-effort caption fetch for one YouTube video through the public InnerTube player endpoint
 * (no API key). YouTube sometimes answers with a bot check; callers keep the source "pending"
 * and the resumable box script (`scripts/fundamentos/ingest.ts`) retries later.
 */
import { parseJson3, type CaptionSegment } from "./chunk";

export class CaptionsUnavailableError extends Error {
  constructor(
    message: string,
    readonly retryable: boolean,
  ) {
    super(message);
  }
}

export type VideoCaptions = {
  videoId: string;
  title: string | null;
  durationS: number | null;
  language: string;
  automatic: boolean;
  segments: CaptionSegment[];
};

const CLIENTS = [
  {
    context: { client: { clientName: "ANDROID", clientVersion: "20.10.38", androidSdkVersion: 30, hl: "pt", gl: "BR" } },
    ua: "com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip",
  },
  {
    context: { client: { clientName: "IOS", clientVersion: "20.10.4", deviceModel: "iPhone16,2", hl: "pt", gl: "BR" } },
    ua: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3 like Mac OS X)",
  },
];

type Track = { baseUrl: string; languageCode: string; kind?: string };

export async function fetchVideoCaptions(videoId: string, fetchImpl: typeof fetch = fetch): Promise<VideoCaptions> {
  let lastReason = "no response";
  let retryable = true;
  for (const c of CLIENTS) {
    let player: any;
    try {
      const res = await fetchImpl("https://www.youtube.com/youtubei/v1/player?prettyPrint=false", {
        method: "POST",
        headers: { "content-type": "application/json", "user-agent": c.ua },
        body: JSON.stringify({ context: c.context, videoId }),
      });
      player = await res.json();
    } catch (e) {
      lastReason = `player fetch failed: ${(e as Error).message}`;
      continue;
    }
    const status = player?.playabilityStatus?.status;
    if (status !== "OK") {
      lastReason = `playability ${status ?? "?"}`;
      continue;
    }
    const tracks: Track[] = player?.captions?.playerCaptionsTracklistRenderer?.captionTracks ?? [];
    const manual = tracks.find((t) => t.languageCode.startsWith("pt") && t.kind !== "asr");
    const auto = tracks.find((t) => t.languageCode.startsWith("pt") && t.kind === "asr");
    const track = manual ?? auto;
    const title = typeof player?.videoDetails?.title === "string" ? player.videoDetails.title : null;
    const durationS = Number(player?.videoDetails?.lengthSeconds) || null;
    if (!track) {
      lastReason = "no Portuguese caption track";
      retryable = tracks.length === 0; // ASR may appear a few hours after upload
      continue;
    }
    const url = new URL(track.baseUrl);
    url.searchParams.set("fmt", "json3");
    const capRes = await fetchImpl(url, { headers: { "user-agent": c.ua } });
    const body = await capRes.text();
    let segments: CaptionSegment[] = [];
    try {
      segments = parseJson3(JSON.parse(body));
    } catch {
      lastReason = `caption body not json3 (${capRes.status})`;
      continue;
    }
    if (!segments.length) {
      lastReason = "empty captions";
      continue;
    }
    return { videoId, title, durationS, language: track.languageCode, automatic: track.kind === "asr", segments };
  }
  throw new CaptionsUnavailableError(lastReason, retryable);
}
