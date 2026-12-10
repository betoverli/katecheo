/** Runtime knobs for the Fundamentos feature (env-overridable, safe defaults). */
function num(name: string, fallback: number): number {
  const raw = typeof process !== "undefined" ? process.env[name] : undefined;
  const n = raw ? Number(raw) : NaN;
  return Number.isFinite(n) && n > 0 ? n : fallback;
}
function str(name: string, fallback: string): string {
  const raw = typeof process !== "undefined" ? process.env[name]?.trim() : undefined;
  return raw || fallback;
}

export const fundConfig = {
  get chatModel() {
    return str("FUNDAMENTOS_CHAT_MODEL", "google/gemini-2.5-flash-lite");
  },
  get embedModel() {
    return str("FUNDAMENTOS_EMBED_MODEL", "google/text-multilingual-embedding-002");
  },
  /** Must match `vector(768)` in migrations/0031_fundamentos.sql. */
  embedDims: 768,
  get dailyLimit() {
    return num("FUNDAMENTOS_DAILY_LIMIT", 30);
  },
  /** Minimum best cosine similarity before the model is even asked (calibrated on the eval set). */
  get minSimilarity() {
    return num("FUNDAMENTOS_MIN_SIMILARITY", 0.62);
  },
  maxQuestionChars: 600,
};
