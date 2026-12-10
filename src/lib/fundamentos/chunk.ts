/** Chunking for PDFs (per page) and timestamped transcripts. Pure, unit-tested. */

export type TextChunk = { ord: number; body: string; page?: number; tStart?: number; tEnd?: number };
export type CaptionSegment = { start: number; end: number; text: string };

const PDF_TARGET_WORDS = 260;
const PDF_MAX_WORDS = 380;
const TX_TARGET_WORDS = 300;
const TX_OVERLAP_SEGMENTS = 2;

function words(s: string): number {
  const t = s.trim();
  return t ? t.split(/\s+/).length : 0;
}

/** Remove repeated header/footer lines ("Fundamentos | Lição 147 pág 3") and tidy whitespace. */
export function cleanPdfPage(text: string): string {
  return text
    .split(/\n/)
    .map((line) => line.replace(/\s+/g, " ").trim())
    .filter((line) => line && !/^fundamentos\s*\|\s*li[cç][aã]o\s*\d+/i.test(line) && !/^p[aá]g\.?\s*\d+$/i.test(line))
    .join("\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

/** Split each PDF page into paragraph-packed chunks; a chunk never spans two pages. */
export function chunkPdfPages(pages: string[], prefix = ""): TextChunk[] {
  const out: TextChunk[] = [];
  pages.forEach((raw, i) => {
    const page = i + 1;
    const clean = cleanPdfPage(raw);
    if (words(clean) < 8) return;
    const paras = clean.split(/\n\s*\n|\n(?=\d+\.\s)/).map((p) => p.replace(/\n/g, " ").trim()).filter(Boolean);
    let buf: string[] = [];
    let n = 0;
    const flush = () => {
      if (!buf.length) return;
      out.push({ ord: out.length, body: (prefix ? `${prefix}\n` : "") + buf.join("\n"), page });
      buf = [];
      n = 0;
    };
    for (const p of paras) {
      const w = words(p);
      if (n && n + w > PDF_MAX_WORDS) flush();
      if (w > PDF_MAX_WORDS) {
        // Very long paragraph: hard-wrap on sentences.
        const sentences = p.split(/(?<=[.!?])\s+/).flatMap((sentence) => {
          // Extraction sometimes yields one huge "sentence": split it by words as a last resort.
          const ws = sentence.split(/\s+/);
          if (ws.length <= PDF_MAX_WORDS) return [sentence];
          const parts: string[] = [];
          for (let k = 0; k < ws.length; k += PDF_TARGET_WORDS) parts.push(ws.slice(k, k + PDF_TARGET_WORDS).join(" "));
          return parts;
        });
        for (const s of sentences) {
          if (n + words(s) > PDF_MAX_WORDS) flush();
          buf.push(s);
          n += words(s);
        }
        continue;
      }
      buf.push(p);
      n += w;
      if (n >= PDF_TARGET_WORDS) flush();
    }
    flush();
  });
  return out;
}

/** Parse YouTube json3 captions into segments (seconds). Drops "[música]" and ">>" markers. */
export function parseJson3(raw: unknown): CaptionSegment[] {
  const events = (raw as { events?: Array<{ tStartMs?: number; dDurationMs?: number; segs?: Array<{ utf8?: string }> }> })?.events;
  if (!Array.isArray(events)) return [];
  const out: CaptionSegment[] = [];
  for (const e of events) {
    if (!e.segs || typeof e.tStartMs !== "number") continue;
    const text = e.segs
      .map((s) => s.utf8 ?? "")
      .join("")
      .replace(/\[(música|music|aplausos|applause|risos)\]/gi, " ")
      .replace(/>>/g, " ")
      .replace(/\s+/g, " ")
      .trim();
    if (!text) continue;
    const start = e.tStartMs / 1000;
    out.push({ start, end: start + (e.dDurationMs ?? 0) / 1000, text });
  }
  return out;
}

/** Pack caption segments into ~300-word chunks with a small segment overlap; keeps start/end seconds. */
export function chunkTranscript(segments: CaptionSegment[], prefix = ""): TextChunk[] {
  const out: TextChunk[] = [];
  let i = 0;
  while (i < segments.length) {
    let n = 0;
    let j = i;
    const parts: string[] = [];
    while (j < segments.length && n < TX_TARGET_WORDS) {
      parts.push(segments[j].text);
      n += words(segments[j].text);
      j += 1;
    }
    const body = parts.join(" ").replace(/\s+/g, " ").trim();
    if (words(body) >= 12) {
      out.push({
        ord: out.length,
        body: (prefix ? `${prefix}\n` : "") + body,
        tStart: Math.floor(segments[i].start),
        tEnd: Math.ceil(segments[j - 1].end),
      });
    }
    if (j >= segments.length) break;
    i = Math.max(j - TX_OVERLAP_SEGMENTS, i + 1);
  }
  return out;
}

export function formatTimestamp(totalSeconds: number): string {
  const s = Math.max(0, Math.floor(totalSeconds));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = s % 60;
  const mm = h ? String(m).padStart(2, "0") : String(m);
  return `${h ? `${h}:` : ""}${mm}:${String(sec).padStart(2, "0")}`;
}

export function youtubeUrlAt(videoId: string, seconds: number | null | undefined): string {
  const t = Math.max(0, Math.floor(seconds ?? 0));
  return `https://www.youtube.com/watch?v=${videoId}${t ? `&t=${t}s` : ""}`;
}

export function pdfUrlAt(pdfUrl: string, page: number | null | undefined): string {
  return page ? `${pdfUrl}#page=${page}` : pdfUrl;
}
