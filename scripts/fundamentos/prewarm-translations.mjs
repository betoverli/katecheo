#!/usr/bin/env node
/**
 * Pre-warm the Fundamentos translation cache (en + es) so no user ever pays
 * the cold-cache wait: catalog + every lesson, through the same public
 * endpoints the app uses. Each request generates only a bounded slice
 * server-side and caches it, so this loops until the endpoint reports
 * translationStatus "translated" (or stops making progress).
 *
 * Usage:
 *   node scripts/fundamentos/prewarm-translations.mjs [baseUrl] [locale...]
 * Defaults: https://katecheo.app en es
 *
 * Safe to re-run: fully cached content returns immediately and consumes no
 * translation budget. Exit code 1 if anything is left untranslated.
 */
const base = (process.argv[2] || "https://katecheo.app").replace(/\/$/, "");
const locales = process.argv.slice(3).length ? process.argv.slice(3) : ["en", "es"];
const MAX_ROUNDS = 60; // catalog slices 40/request; lessons 80/request
const CONCURRENCY = 3;

async function getJson(path) {
  const started = Date.now();
  const res = await fetch(`${base}${path}`, { signal: AbortSignal.timeout(120_000) });
  const body = await res.json().catch(() => null);
  return { status: res.status, body, ms: Date.now() - started };
}

/** Repeat a request until fully translated; returns rounds used + final status. */
async function warm(label, path) {
  let last = null;
  let fastPartials = 0;
  for (let round = 1; round <= MAX_ROUNDS; round++) {
    const { status, body, ms } = await getJson(path);
    if (status !== 200 || !body) throw new Error(`${label}: HTTP ${status}`);
    last = body.translationStatus;
    if (last === "translated" || last === "original") {
      console.log(`${label}: ${last} after ${round} request(s), last ${ms}ms`);
      return { rounds: round, status: last };
    }
    // partial/fallback: another slice was cached (or budget/AI hiccup) — retry.
    // Fast partials mean no generation happened (budget exhausted): stop
    // instead of hammering, every request still consumes daily budget.
    fastPartials = ms < 3000 ? fastPartials + 1 : 0;
    if (fastPartials >= 3) {
      console.warn(`${label}: ${last} with no generation happening (budget?) — stopping`);
      return { rounds: round, status: last };
    }
    if (round % 5 === 0) console.log(`${label}: still ${last} after ${round} requests (${ms}ms)`);
  }
  console.warn(`${label}: gave up after ${MAX_ROUNDS} requests, status ${last}`);
  return { rounds: MAX_ROUNDS, status: last };
}

async function pool(items, worker) {
  const results = [];
  let next = 0;
  await Promise.all(
    Array.from({ length: Math.min(CONCURRENCY, items.length) }, async () => {
      while (next < items.length) {
        const i = next++;
        results[i] = await worker(items[i]);
      }
    }),
  );
  return results;
}

const pt = await getJson("/api/native/v1/fundamentos/catalog?locale=pt");
if (pt.status !== 200) throw new Error(`catalog pt: HTTP ${pt.status}`);
const lessonKeys = [
  ...pt.body.cycles.flatMap((c) => c.lessons.map((l) => l.lessonKey)),
  ...(pt.body.extras ?? []).map((l) => l.lessonKey),
];
console.log(`base=${base} locales=${locales.join(",")} lessons=${lessonKeys.length}`);

let failures = 0;
for (const locale of locales) {
  const catalog = await warm(`catalog ${locale}`, `/api/native/v1/fundamentos/catalog?locale=${locale}`);
  if (catalog.status !== "translated") failures++;
  const lessons = await pool(lessonKeys, (key) =>
    warm(`lesson ${key} ${locale}`, `/api/native/v1/fundamentos/lessons/${key}?locale=${locale}`).catch((e) => {
      console.warn(`lesson ${key} ${locale}: ${e.message}`);
      return { rounds: 0, status: "error" };
    }),
  );
  const done = lessons.filter((l) => l.status === "translated" || l.status === "original").length;
  failures += lessons.length - done;
  console.log(`== ${locale}: catalog ${catalog.status}, lessons ${done}/${lessons.length} translated`);
}
process.exit(failures ? 1 : 0);
