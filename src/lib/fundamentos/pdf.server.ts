/** Download a lesson PDF and extract text per page (unpdf = serverless pdf.js build). */
import { createHash } from "node:crypto";
import { extractText, getDocumentProxy, getResolvedPDFJS } from "unpdf";
import type { LessonBlock } from "./lesson-blocks";
import {
  blocksFromPdfPages,
  cellRectsFromOperatorList,
  type PdfCellRect,
  type PdfOperatorList,
  type PdfOps,
  type PdfPageItems,
  type PdfTextItem,
} from "./pdf-blocks";

export async function fetchPdfPages(url: string, fetchImpl: typeof fetch = fetch): Promise<{ pages: string[]; bytes: number }> {
  const res = await fetchImpl(url);
  if (!res.ok) throw new Error(`pdf ${res.status}`);
  const buf = new Uint8Array(await res.arrayBuffer());
  const pdf = await getDocumentProxy(buf);
  const { text } = await extractText(pdf, { mergePages: false });
  return { pages: Array.isArray(text) ? text : [String(text)], bytes: buf.byteLength };
}

type TextContentItem = {
  str?: string;
  fontName?: string;
  transform?: number[];
  width?: number;
  height?: number;
};

/**
 * Structured reader blocks from the apostila PDF's own typography
 * (pdf-blocks.ts). This is the formatting source of truth: headings,
 * quotes, lists, tables and emphasis come from the document, never from
 * plain-text heuristics. Throws when the PDF is unreachable/unreadable —
 * callers surface that instead of silently serving guessed formatting.
 */
export async function fetchPdfBlocks(
  url: string,
  fetchImpl: typeof fetch = fetch,
): Promise<{ blocks: LessonBlock[]; pdfHash: string; bytes: number; pages: number }> {
  const res = await fetchImpl(url);
  if (!res.ok) throw new Error(`pdf ${res.status}`);
  const buf = new Uint8Array(await res.arrayBuffer());
  const pdfHash = createHash("sha256").update(buf).digest("hex");
  const pdf = await getDocumentProxy(buf);
  const { OPS } = (await getResolvedPDFJS()) as unknown as { OPS: PdfOps };
  const pages: PdfPageItems[] = [];
  for (let pageNumber = 1; pageNumber <= pdf.numPages; pageNumber++) {
    const page = await pdf.getPage(pageNumber);
    const content = await page.getTextContent();
    const styles = (content.styles ?? {}) as Record<string, { fontFamily?: string; ascent?: number }>;
    const items: PdfTextItem[] = [];
    for (const raw of content.items as TextContentItem[]) {
      if (typeof raw.str !== "string" || !raw.fontName || !raw.transform) continue;
      const style = styles[raw.fontName];
      items.push({
        str: raw.str,
        font: raw.fontName,
        family: style?.fontFamily ?? null,
        ascent: typeof style?.ascent === "number" ? style.ascent : null,
        x: raw.transform[4] ?? 0,
        y: raw.transform[5] ?? 0,
        w: raw.width ?? 0,
        h: raw.height ?? 0,
      });
    }
    // Filled rectangles for vector tables. A page whose operator list
    // cannot be read still yields its text; only the table structure is
    // absent, never the lesson.
    let cells: PdfCellRect[] = [];
    try {
      cells = cellRectsFromOperatorList((await page.getOperatorList()) as PdfOperatorList, OPS);
    } catch (error) {
      console.error("[fundamentos] pdf operator list failed", pageNumber, error);
    }
    pages.push({
      page: pageNumber,
      width: (page.view[2] ?? 0) - (page.view[0] ?? 0),
      height: (page.view[3] ?? 0) - (page.view[1] ?? 0),
      items,
      cells,
    });
  }
  return { blocks: blocksFromPdfPages(pages, "pt"), pdfHash, bytes: buf.byteLength, pages: pdf.numPages };
}
