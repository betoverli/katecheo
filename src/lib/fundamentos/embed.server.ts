/**
 * Embeddings through Vercel AI Gateway (AI SDK). OIDC on Vercel; AI_GATEWAY_API_KEY or VERCEL_OIDC_TOKEN elsewhere.
 * The gateway rate-limits embedding models per minute (5 req/min on the current plan), so bulk
 * ingestion paces itself (FUNDAMENTOS_EMBED_MIN_INTERVAL_MS) and waits out 429s.
 */
import { embed, embedMany } from "ai";
import { fundConfig } from "./config";

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
let lastCallAt = 0;

function isRateLimit(e: unknown): boolean {
  const msg = String((e as Error)?.message ?? e);
  return /rate limit|429|requests per minute/i.test(msg);
}

async function paced<T>(fn: () => Promise<T>, attempts = 6): Promise<T> {
  const minInterval = Number(process.env.FUNDAMENTOS_EMBED_MIN_INTERVAL_MS ?? 0) || 0;
  for (let i = 0; ; i += 1) {
    const wait = lastCallAt + minInterval - Date.now();
    if (wait > 0) await sleep(wait);
    lastCallAt = Date.now();
    try {
      return await fn();
    } catch (e) {
      if (!isRateLimit(e) || i >= attempts - 1) throw e;
      await sleep(30_000 + i * 15_000);
    }
  }
}

export async function embedTexts(values: string[]): Promise<{ embeddings: number[][]; tokens: number }> {
  const out: number[][] = [];
  let tokens = 0;
  const BATCH = 32; // ~16k tokens per request, under the provider's per-request cap
  for (let i = 0; i < values.length; i += BATCH) {
    const { embeddings, usage } = await paced(() =>
      embedMany({ model: fundConfig.embedModel, values: values.slice(i, i + BATCH), maxRetries: 0 }),
    );
    out.push(...embeddings);
    tokens += usage?.tokens ?? 0;
  }
  return { embeddings: out, tokens };
}

/** Query embedding (single request, no long waits — callers fall back to full-text search). */
export async function embedQuery(text: string): Promise<number[]> {
  const { embedding } = await embed({ model: fundConfig.embedModel, value: text, maxRetries: 1 });
  return embedding;
}

/** Several query embeddings in ONE request (the gateway limits requests per minute, not inputs). */
export async function embedQueries(values: string[]): Promise<number[][]> {
  if (!values.length) return [];
  if (values.length === 1) return [await embedQuery(values[0])];
  const { embeddings } = await embedMany({ model: fundConfig.embedModel, values, maxRetries: 1 });
  return embeddings;
}
