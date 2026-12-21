/**
 * Native lesson reading: rebuild a lesson's text from its ingested PDF chunks
 * (fund_chunks, ordered by ord). Pure (no I/O) so it is unit-testable.
 *
 * Each chunk body starts with an ingest prefix line added for retrieval
 * context ("Lição 147 — <title> · apostila (PDF)", or just "<title> ·
 * apostila (PDF)" for unnumbered specials — see ingest.server.ts
 * lessonLabel/KIND_LABEL). That line is not part of the lesson and is
 * stripped here. Paragraphs inside a chunk are newline-separated
 * (chunkPdfPages joins the page's paragraphs with "\n").
 *
 * Known reconstruction limits (inherent to chunking, not fixable here):
 * - A paragraph split across PDF pages stays split (chunks never span pages).
 * - A very long paragraph was hard-wrapped into sentence groups at ingest;
 *   those groups come back as separate paragraphs.
 * - Pages with fewer than 8 words were skipped at ingest.
 */

export type LessonChunkRow = {
  ord: number;
  body: string;
  page: number | null;
};

export type LessonParagraph = {
  text: string;
  page: number | null;
  /** Computed on the Portuguese source; carry it over after translation. */
  heading: boolean;
};

/** Ingest prefix: anything ending in "· apostila (PDF)" as the first line. */
const PREFIX_LINE = /·\s*apostila\s*\(pdf\)\s*$/i;

/** A short all-caps or numbered line reads as a section heading in the reader. */
export function isHeadingParagraph(text: string): boolean {
  const t = text.trim();
  if (!t || t.length > 90) return false;
  if (/^\d{1,2}[.)]\s+\S/.test(t) && !/[.!?;:]$/.test(t)) return true;
  const letters = t.replace(/[^\p{L}]/gu, "");
  return letters.length >= 4 && letters === letters.toUpperCase() && letters !== letters.toLowerCase();
}

export function paragraphsFromChunks(rows: LessonChunkRow[]): LessonParagraph[] {
  const out: LessonParagraph[] = [];
  for (const row of [...rows].sort((a, b) => a.ord - b.ord)) {
    const lines = row.body.split("\n");
    if (lines.length > 1 && PREFIX_LINE.test(lines[0].trim())) lines.shift();
    for (const raw of lines) {
      const text = raw.replace(/\s+/g, " ").trim();
      if (!text) continue;
      // Defensive: a prefix line that survived (e.g. single-line chunk) is not content.
      if (PREFIX_LINE.test(text) && text.length <= 160) continue;
      // Drop an exact repeat of the previous paragraph (page-boundary artefact).
      if (out.length && out[out.length - 1].text === text) continue;
      out.push({ text, page: row.page ?? null, heading: isHeadingParagraph(text) });
    }
  }
  return out;
}
