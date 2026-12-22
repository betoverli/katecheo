import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  blobConfiguredFromEnv,
  encodeLessonImageWebP,
  hostLessonImage,
  lessonImagePathname,
  LESSON_IMAGE_CACHE_MAX_AGE,
  type LessonImagePut,
  type PdfImagePixels,
} from "./lesson-image.server.ts";

/** RGB gradient fixture, larger than the 1200px cap. */
function rgbFixture(width: number, height: number): PdfImagePixels {
  const data = new Uint8ClampedArray(width * height * 3);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const at = (y * width + x) * 3;
      data[at] = Math.round((x / width) * 255);
      data[at + 1] = Math.round((y / height) * 255);
      data[at + 2] = 128;
    }
  }
  return { width, height, data, kind: 2 };
}

describe("lesson image hosting", () => {
  it("encodes raw PDF pixels to WebP capped at 1200px wide", async () => {
    const encoded = await encodeLessonImageWebP(rgbFixture(2400, 1200));
    assert.equal(encoded.width, 1200);
    assert.equal(encoded.height, 600);
    assert.equal(encoded.webp.subarray(0, 4).toString(), "RIFF");
    assert.equal(encoded.webp.subarray(8, 12).toString(), "WEBP");
    // Smaller than the cap: never enlarged (L54's diagram is 579px).
    const small = await encodeLessonImageWebP(rgbFixture(579, 618));
    assert.deepEqual([small.width, small.height], [579, 618]);
  });

  it("flattens transparency onto white (diagrams are drawn for the white page)", async () => {
    const data = new Uint8ClampedArray(8 * 8 * 4); // fully transparent black
    const encoded = await encodeLessonImageWebP({ width: 8, height: 8, data, kind: 3 });
    const { default: sharp } = await import("sharp");
    const { data: raw, info } = await sharp(encoded.webp).raw().toBuffer({ resolveWithObject: true });
    assert.equal(info.channels, 3);
    assert.ok(raw[0] > 250 && raw[1] > 250 && raw[2] > 250, "transparent becomes white, not black");
  });

  it("rejects truncated pixels instead of encoding garbage", async () => {
    await assert.rejects(
      encodeLessonImageWebP({ width: 100, height: 100, data: new Uint8ClampedArray(10), kind: 2 }),
      /truncated/,
    );
  });

  it("uploads to a content-hash pathname with immutable caching (mocked Blob)", async () => {
    const calls: Array<{ pathname: string; body: Buffer; options: Parameters<LessonImagePut>[2] }> = [];
    const putImpl: LessonImagePut = async (pathname, body, options) => {
      calls.push({ pathname, body, options });
      return { url: `https://store.public.blob.vercel-storage.com/${pathname}` };
    };
    const hosted = await hostLessonImage(rgbFixture(1600, 900), { putImpl, token: "test-token" });
    assert.equal(calls.length, 1);
    assert.match(calls[0].pathname, /^fundamentos\/img\/[0-9a-f]{64}\.webp$/);
    assert.equal(calls[0].pathname, lessonImagePathname(calls[0].body));
    assert.equal(calls[0].options.access, "public");
    assert.equal(calls[0].options.contentType, "image/webp");
    assert.equal(calls[0].options.addRandomSuffix, false);
    assert.equal(calls[0].options.allowOverwrite, true);
    assert.equal(calls[0].options.cacheControlMaxAge, LESSON_IMAGE_CACHE_MAX_AGE);
    assert.equal(calls[0].options.token, "test-token");
    assert.equal(hosted?.url, `https://store.public.blob.vercel-storage.com/${calls[0].pathname}`);
    assert.deepEqual([hosted?.width, hosted?.height], [1200, 675]);
  });

  it("degrades to no image when Blob is unconfigured or the upload fails", async () => {
    let called = false;
    const putImpl: LessonImagePut = async () => {
      called = true;
      return { url: "https://example.invalid/x.webp" };
    };
    assert.equal(await hostLessonImage(rgbFixture(10, 10), { putImpl, blobConfigured: false }), null);
    assert.equal(called, false);
    const failing: LessonImagePut = async () => {
      throw new Error("blob unavailable");
    };
    assert.equal(await hostLessonImage(rgbFixture(10, 10), { putImpl: failing }), null);
  });

  it("recognises Blob credentials from the environment", () => {
    assert.equal(blobConfiguredFromEnv({}), false);
    assert.equal(blobConfiguredFromEnv({ BLOB_READ_WRITE_TOKEN: "x" }), true);
    assert.equal(blobConfiguredFromEnv({ VERCEL_OIDC_TOKEN: "x" }), false);
    assert.equal(blobConfiguredFromEnv({ VERCEL_OIDC_TOKEN: "x", BLOB_STORE_ID: "store_1" }), true);
  });
});
