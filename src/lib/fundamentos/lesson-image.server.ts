/**
 * Hosting for content images extracted from the apostila PDFs.
 *
 * Pixels come from pdf.js (pdf.server.ts); here they are re-encoded to
 * WebP (max 1200px wide — the audit measured 0.84 MB total for all 26
 * content images at that size, and 1200px is enough for pinch-zoom on
 * a phone) and uploaded to Vercel Blob under a content-hash pathname,
 * so re-extracting the same lesson is idempotent and the CDN cache can
 * be effectively immutable. Alpha is flattened onto white: the
 * diagrams are drawn for the apostila's white page, and transparent
 * backgrounds would put black diagram text on the reader's dark canvas.
 *
 * Graceful degradation: when no Blob credentials are configured
 * (preview/local, or before the store is created) or an upload fails,
 * the image is omitted and the extraction is marked incomplete — the
 * lesson text still serves, but callers must not persist the blocks,
 * so the images appear on a later read once Blob is available instead
 * of being cached away. Credentials are the usual Vercel Blob ones:
 * BLOB_READ_WRITE_TOKEN, or VERCEL_OIDC_TOKEN + BLOB_STORE_ID when the
 * store is connected through OIDC.
 */
import { createHash } from "node:crypto";

/** Raw pixels as pdf.js hands them out (ImageKind: 1 gray, 2 RGB, 3 RGBA). */
export type PdfImagePixels = {
  width: number;
  height: number;
  data: Uint8Array | Uint8ClampedArray;
  kind: number;
};

export type EncodedLessonImage = {
  webp: Buffer;
  width: number;
  height: number;
};

export type LessonImagePut = (
  pathname: string,
  body: Buffer,
  options: {
    access: "public";
    contentType: string;
    addRandomSuffix: boolean;
    allowOverwrite: boolean;
    cacheControlMaxAge: number;
    token?: string;
  },
) => Promise<{ url: string }>;

export type LessonImageDeps = {
  /** Injected in tests/harness; defaults to @vercel/blob's put. */
  putImpl?: LessonImagePut;
  /** Injected in tests; defaults to process.env.BLOB_READ_WRITE_TOKEN. */
  token?: string;
  /** Whether Blob credentials exist; defaults to the env check below. */
  blobConfigured?: boolean;
};

export const LESSON_IMAGE_MAX_WIDTH = 1200;
/** Content-hash pathnames never change bytes; cache for a year. */
export const LESSON_IMAGE_CACHE_MAX_AGE = 60 * 60 * 24 * 365;

export function blobConfiguredFromEnv(env: NodeJS.ProcessEnv = process.env): boolean {
  return Boolean(env.BLOB_READ_WRITE_TOKEN || (env.VERCEL_OIDC_TOKEN && env.BLOB_STORE_ID));
}

function channelsFor(pixels: PdfImagePixels): 1 | 3 | 4 {
  if (pixels.kind === 1) return 1;
  if (pixels.kind === 2) return 3;
  if (pixels.kind === 3) return 4;
  throw new Error(`unsupported pdf image kind ${pixels.kind}`);
}

/** Re-encode raw PDF pixels to WebP, at most 1200px wide, on white. */
export async function encodeLessonImageWebP(pixels: PdfImagePixels): Promise<EncodedLessonImage> {
  const channels = channelsFor(pixels);
  const expected = pixels.width * pixels.height * channels;
  if (pixels.width <= 0 || pixels.height <= 0 || pixels.data.length < expected) {
    throw new Error(`pdf image pixels truncated: ${pixels.width}x${pixels.height} kind ${pixels.kind}, ${pixels.data.length} bytes`);
  }
  // Dynamic import: sharp is a native module; loading it only when a
  // lesson actually has content images keeps text-only paths light.
  const { default: sharp } = await import("sharp");
  const { data, info } = await sharp(Buffer.from(pixels.data.buffer, pixels.data.byteOffset, expected), {
    raw: { width: pixels.width, height: pixels.height, channels },
  })
    .flatten({ background: "#ffffff" })
    .resize({ width: LESSON_IMAGE_MAX_WIDTH, withoutEnlargement: true })
    .webp({ quality: 82 })
    .toBuffer({ resolveWithObject: true });
  return { webp: data, width: info.width, height: info.height };
}

/** Content-addressed Blob pathname for an encoded image. */
export function lessonImagePathname(webp: Buffer): string {
  return `fundamentos/img/${createHash("sha256").update(webp).digest("hex")}.webp`;
}

async function defaultPut(): Promise<LessonImagePut> {
  const { put } = await import("@vercel/blob");
  return put as unknown as LessonImagePut;
}

/**
 * Encode + upload one image. Returns null (and logs) when Blob is not
 * configured or the upload fails — the caller marks the extraction
 * incomplete and serves the lesson without the picture for now.
 */
export async function hostLessonImage(
  pixels: PdfImagePixels,
  deps: LessonImageDeps = {},
): Promise<{ url: string; width: number; height: number } | null> {
  const configured = deps.blobConfigured ?? (deps.putImpl ? true : blobConfiguredFromEnv());
  if (!configured) {
    console.warn(
      "[fundamentos] lesson image skipped: Vercel Blob not configured " +
        "(set BLOB_READ_WRITE_TOKEN, or connect the store for VERCEL_OIDC_TOKEN + BLOB_STORE_ID)",
    );
    return null;
  }
  try {
    const encoded = await encodeLessonImageWebP(pixels);
    const put = deps.putImpl ?? (await defaultPut());
    const token = deps.token ?? process.env.BLOB_READ_WRITE_TOKEN;
    const result = await put(lessonImagePathname(encoded.webp), encoded.webp, {
      access: "public",
      contentType: "image/webp",
      addRandomSuffix: false,
      // Same hash = same bytes; re-extraction must not fail on exists.
      allowOverwrite: true,
      cacheControlMaxAge: LESSON_IMAGE_CACHE_MAX_AGE,
      ...(token ? { token } : {}),
    });
    return { url: result.url, width: encoded.width, height: encoded.height };
  } catch (error) {
    console.error("[fundamentos] lesson image hosting failed", error);
    return null;
  }
}
