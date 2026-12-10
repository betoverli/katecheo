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
  /** Above this top similarity the model must answer from the chunks (no "vague" refusal). */
  get strongSimilarity() {
    return num("FUNDAMENTOS_STRONG_SIMILARITY", 0.72);
  },
  maxQuestionChars: 600,
  /**
   * Source kinds used for answers and ingestion. v1 = PDFs only (video transcripts postponed);
   * set FUNDAMENTOS_SOURCE_KINDS="pdf,edited,live" to enable videos later.
   */
  get sourceKinds(): Array<"pdf" | "edited" | "live"> {
    const raw = str("FUNDAMENTOS_SOURCE_KINDS", "pdf");
    const kinds = raw.split(",").map((k) => k.trim()).filter((k): k is "pdf" | "edited" | "live" => k === "pdf" || k === "edited" || k === "live");
    return kinds.length ? kinds : ["pdf"];
  },
  get videosEnabled(): boolean {
    return this.sourceKinds.some((k) => k !== "pdf");
  },
};
