import type { RetrievedChunk, SourceKind } from "./grounding";

/** Default cosine similarity (live vs. best edited chunk of the same lesson) at/above which the live chunk repeats the edited video. */
export const LIVE_DEDUP_DEFAULT_THRESHOLD = 0.92;

/**
 * FUNDAMENTOS_LIVE_DEDUP_THRESHOLD overrides the default; <= 0 or >= 1 disables deduplication.
 * Returns null when disabled.
 */
export function liveDedupThreshold(
  raw: string | undefined = process.env.FUNDAMENTOS_LIVE_DEDUP_THRESHOLD,
): number | null {
  const n = raw === undefined || raw.trim() === "" ? LIVE_DEDUP_DEFAULT_THRESHOLD : Number(raw);
  if (!Number.isFinite(n) || n <= 0 || n >= 1) return null;
  return n;
}

/** Dedup only makes sense when both edited videos and lives are searched. */
export function liveDedupApplies(
  kinds: readonly SourceKind[],
  chunks: readonly RetrievedChunk[],
  threshold: number | null,
): boolean {
  return (
    threshold !== null &&
    kinds.includes("edited") &&
    kinds.includes("live") &&
    chunks.some((c) => c.kind === "live")
  );
}

/** Best edited match of one live chunk (same lesson). */
export type LiveEditedMatch = { liveId: number; sim: number; edited: RetrievedChunk };

/**
 * Pure step: drop each live chunk whose best edited match is >= threshold. If that edited chunk is
 * not in the list yet, put it where the live chunk was, keeping the live chunk's fused score so the
 * lesson ranking is unchanged. Order of the remaining chunks is preserved.
 */
export function applyLiveDedup(
  chunks: RetrievedChunk[],
  matches: readonly LiveEditedMatch[],
  threshold: number,
): RetrievedChunk[] {
  const byLive = new Map(matches.map((m) => [m.liveId, m]));
  const present = new Set(chunks.map((c) => c.chunkId));
  const out: RetrievedChunk[] = [];
  for (const c of chunks) {
    const m = c.kind === "live" ? byLive.get(c.chunkId) : undefined;
    if (!m || m.sim < threshold) {
      out.push(c);
      continue;
    }
    if (!present.has(m.edited.chunkId)) {
      out.push({ ...m.edited, kind: "edited", score: c.score });
      present.add(m.edited.chunkId);
    }
  }
  return out;
}
