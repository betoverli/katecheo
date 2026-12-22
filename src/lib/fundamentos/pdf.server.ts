/** Download a lesson PDF and extract text per page (unpdf = serverless pdf.js build). */
import { createHash } from "node:crypto";
import { extractText, getDocumentProxy, getResolvedPDFJS, registerImageDecoders } from "unpdf";
import type { LessonBlock } from "./lesson-blocks";
import { hostLessonImage, type LessonImageDeps, type PdfImagePixels } from "./lesson-image.server";
import {
  blocksFromPdfPages,
  cellRectsFromOperatorList,
  imagePlacementsFromOperatorList,
  isContentImagePage,
  type PdfCellRect,
  type PdfImagePlacement,
  type PdfOperatorList,
  type PdfOps,
  type PdfPageImage,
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

type PdfPageProxy = {
  view: number[];
  getTextContent: () => Promise<{ items: unknown[]; styles?: Record<string, { fontFamily?: string; ascent?: number }> }>;
  getOperatorList: () => Promise<unknown>;
  objs: { get: (id: string, callback: (value: unknown) => void) => void };
  commonObjs: { get: (id: string, callback: (value: unknown) => void) => void };
  cleanup?: () => void;
};

/** Resolve one painted image's pixels from pdf.js, or null. */
async function imagePixels(page: PdfPageProxy, placement: PdfImagePlacement): Promise<PdfImagePixels | null> {
  if (placement.inline) return placement.inline;
  if (!placement.id) return null;
  const objects = placement.id.startsWith("g_") ? page.commonObjs : page.objs;
  const value = await new Promise<unknown>((resolve) => {
    try {
      objects.get(placement.id as string, resolve);
    } catch {
      resolve(null);
    }
  });
  const image = value as Partial<PdfImagePixels> | null;
  if (!image || typeof image.width !== "number" || typeof image.height !== "number" || !image.data || typeof image.kind !== "number") {
    return null;
  }
  return image as PdfImagePixels;
}

/**
 * Structured reader blocks from the apostila PDF's own typography
 * (pdf-blocks.ts). This is the formatting source of truth: headings,
 * quotes, lists, tables, images and emphasis come from the document,
 * never from plain-text heuristics. Throws when the PDF is
 * unreachable/unreadable — callers surface that instead of silently
 * serving guessed formatting.
 *
 * `complete` is false when a content image could not be hosted (Blob
 * not configured yet, upload failure, unreadable pixels): the blocks
 * still serve, but callers must not persist them, or the missing
 * pictures would be cached away. `imageCount` is the number of image
 * blocks in the result.
 */
export async function fetchPdfBlocks(
  url: string,
  fetchImpl: typeof fetch = fetch,
  imageDeps: LessonImageDeps = {},
): Promise<{ blocks: LessonBlock[]; pdfHash: string; bytes: number; pages: number; complete: boolean; imageCount: number }> {
  const res = await fetchImpl(url);
  if (!res.ok) throw new Error(`pdf ${res.status}`);
  const buf = new Uint8Array(await res.arrayBuffer());
  const pdfHash = createHash("sha256").update(buf).digest("hex");
  // JPEG 2000 / JBIG2 decoders for the serverless pdf.js build, and
  // pixel (not bitmap) image objects: with offscreen-canvas / image
  // decoder support on, pdf.js hands out bitmaps and objs resolve to
  // null in Node, which would silently drop every picture.
  registerImageDecoders();
  const pdf = await getDocumentProxy(buf, {
    isOffscreenCanvasSupported: false,
    isImageDecoderSupported: false,
  });
  const { OPS } = (await getResolvedPDFJS()) as unknown as { OPS: PdfOps };
  const pages: PdfPageItems[] = [];
  let complete = true;
  let imageCount = 0;
  try {
    for (let pageNumber = 1; pageNumber <= pdf.numPages; pageNumber++) {
      const page = (await pdf.getPage(pageNumber)) as unknown as PdfPageProxy;
      try {
        const content = await page.getTextContent();
        const styles = content.styles ?? {};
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
        // Filled rectangles (vector tables) and painted images from the
        // operator list. A page whose operator list cannot be read
        // still yields its text; only the structure is absent, never
        // the lesson — but the extraction is then incomplete, so the
        // result is not persisted as if it were whole.
        let cells: PdfCellRect[] = [];
        const images: PdfPageImage[] = [];
        try {
          const operatorList = (await page.getOperatorList()) as PdfOperatorList;
          cells = cellRectsFromOperatorList(operatorList, OPS);
          if (isContentImagePage(pageNumber, pdf.numPages)) {
            for (const placement of imagePlacementsFromOperatorList(operatorList, OPS)) {
              const pixels = await imagePixels(page, placement);
              const hosted = pixels ? await hostLessonImage(pixels, imageDeps) : null;
              if (!hosted) {
                complete = false;
                console.error(
                  "[fundamentos] content image not hosted",
                  url,
                  "page",
                  pageNumber,
                  placement.id ?? "inline",
                );
                continue;
              }
              images.push({
                x0: placement.x0,
                y0: placement.y0,
                x1: placement.x1,
                y1: placement.y1,
                url: hosted.url,
                width: hosted.width,
                height: hosted.height,
              });
              imageCount++;
            }
          }
        } catch (error) {
          // An unreadable interior page might be hiding a content
          // image; template pages cannot, so they keep the old
          // degrade-and-persist behaviour.
          if (isContentImagePage(pageNumber, pdf.numPages)) complete = false;
          console.error("[fundamentos] pdf operator list failed", pageNumber, error);
        }
        pages.push({
          page: pageNumber,
          width: (page.view[2] ?? 0) - (page.view[0] ?? 0),
          height: (page.view[3] ?? 0) - (page.view[1] ?? 0),
          items,
          cells,
          images,
        });
      } finally {
        page.cleanup?.();
      }
    }
  } finally {
    await (pdf as unknown as { destroy?: () => Promise<void> }).destroy?.().catch(() => undefined);
  }
  return {
    blocks: blocksFromPdfPages(pages, "pt"),
    pdfHash,
    bytes: buf.byteLength,
    pages: pdf.numPages,
    complete,
    imageCount,
  };
}
