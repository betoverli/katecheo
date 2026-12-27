/**
 * NDJSON streaming protocol for the Fundamentos ask endpoint (opt-in: `stream: true`
 * in the POST body; without it the endpoint answers with the classic single JSON body,
 * so older app builds are unaffected).
 *
 * One JSON object per line:
 *   { "type": "delta", "text": "…" }   — next slice of the PROVISIONAL answer text
 *   { "type": "reset" }                — discard the provisional text (a retry attempt
 *                                        is replacing the answer; new deltas follow)
 *   { "type": "final", "status": 200, "body": { … } }
 *                                      — authoritative result: the exact same body the
 *                                        non-streaming endpoint returns, AFTER citation
 *                                        validation/grounding. Always replaces whatever
 *                                        the deltas showed (a refusal has covered=false
 *                                        and an empty answer).
 *   { "type": "error", "error": "ai_unavailable" } — the ask failed mid-stream.
 *
 * Provisional text is a display convenience only: it is the model's raw answer with the
 * [S#] citation markers stripped (they are only renumbered/validated in the final
 * grounding pass). Nothing provisional is ever persisted — the server stores exactly
 * the final body, like the non-streaming path.
 */

export type FundAskStreamEvent =
  | { type: "delta"; text: string }
  | { type: "reset" }
  | { type: "final"; status: number; body: unknown }
  | { type: "error"; error: string };

/** Callbacks the ask pipeline uses to publish provisional answer text. */
export type FundAskStreamSink = {
  onDelta: (text: string) => void;
  onReset: () => void;
};

export function encodeAskStreamEvent(event: FundAskStreamEvent): string {
  return `${JSON.stringify(event)}\n`;
}

export function parseAskStreamEvent(line: string): FundAskStreamEvent | null {
  let raw: unknown;
  try {
    raw = JSON.parse(line);
  } catch {
    return null;
  }
  if (!raw || typeof raw !== "object") return null;
  const e = raw as { type?: unknown; text?: unknown; status?: unknown; body?: unknown; error?: unknown };
  switch (e.type) {
    case "delta":
      return typeof e.text === "string" ? { type: "delta", text: e.text } : null;
    case "reset":
      return { type: "reset" };
    case "final":
      return typeof e.status === "number" && "body" in e
        ? { type: "final", status: e.status, body: e.body }
        : null;
    case "error":
      return typeof e.error === "string" ? { type: "error", error: e.error } : null;
    default:
      return null;
  }
}

/**
 * Display form of the model's still-growing raw answer: citation markers ([S1],
 * [S2, S4], plus a half-typed trailing one) removed and whitespace tidied, so the
 * provisional text reads cleanly. The final event's grounded text — markers
 * renumbered to lesson indices — replaces it wholesale.
 */
export function provisionalAnswerText(raw: string): string {
  return raw
    .replace(/\[\s*S\d+(?:\s*,\s*S?\d+)*\s*\]/g, "")
    .replace(/\[\s*S?\d*(?:\s*,\s*S?\d*)*\s*$/, "")
    .replace(/[ \t]{2,}/g, " ")
    .replace(/[ \t]+([.,;:!?])/g, "$1")
    .replace(/[ \t]+\n/g, "\n")
    .replace(/[ \t]+$/, "");
}
