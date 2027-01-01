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
    return str("FUNDAMENTOS_CHAT_MODEL", "google/gemini-2.5-flash");
  },
  /** Query rewrite / language detection model: always cheap, independent of the answer model. */
  get expandModel() {
    return str("FUNDAMENTOS_EXPAND_MODEL", "google/gemini-2.5-flash-lite");
  },
  /** Lesson/catalog translation model: defaults to the chat model (doctrinal fidelity). */
  get translateModel() {
    return str("FUNDAMENTOS_TRANSLATE_MODEL", this.chatModel);
  },
  /**
   * Last-resort translation model, from a DIFFERENT provider family than
   * the primary (OpenAI vs the primary's Google): called only for a single
   * segment the primary model returned nothing usable for on both
   * plain-text prompts. Never used for batches or as a primary path.
   */
  get translateAltModel() {
    return str("FUNDAMENTOS_TRANSLATE_ALT_MODEL", "openai/gpt-4.1-mini");
  },
  /**
   * Daily cap on translation requests that miss the cache (public endpoint
   * cost guard). Sized to fit a full en+es pre-warm of catalog + lessons
   * (scripts/fundamentos/prewarm-translations.mjs) in one day; steady-state
   * traffic is cache hits, which are never budget-limited.
   */
  get translateDailyLimit() {
    return num("FUNDAMENTOS_TRANSLATE_DAILY_LIMIT", 3000);
  },
  /** Quiz generation model: defaults to the chat model (same fidelity bar as translations). */
  get quizModel() {
    return str("FUNDAMENTOS_QUIZ_MODEL", this.chatModel);
  },
  /**
   * Lesson cycles whose DRAFT quizzes the native endpoints may serve as
   * pilot content (Ciclos 1–2 in pt; the review surface is the TestFlight
   * build itself). Published quizzes are served for any lesson regardless
   * of this list.
   */
  get quizPilotCycles(): number[] {
    const raw = str("FUNDAMENTOS_QUIZ_PILOT_CYCLES", "1,2");
    const cycles = raw
      .split(",")
      .map((v) => Number(v.trim()))
      .filter((n) => Number.isInteger(n) && n > 0);
    return cycles.length ? cycles : [1, 2];
  },
  /** Daily cap on quiz generations (one per lesson+locale, ever — this only bounds abuse/retries). */
  get quizDailyLimit() {
    return num("FUNDAMENTOS_QUIZ_DAILY_LIMIT", 40);
  },
  get embedModel() {
    return str("FUNDAMENTOS_EMBED_MODEL", "google/text-multilingual-embedding-002");
  },
  /** Optional cap on Gemini 2.5 "thinking" tokens for the answer call (cost control when the chat model is gemini-2.5-flash). Unset = model default. */
  get thinkingBudget(): number | null {
    const raw = typeof process !== "undefined" ? process.env.FUNDAMENTOS_THINKING_BUDGET : undefined;
    const n = raw ? Number(raw) : NaN;
    if (Number.isFinite(n) && n >= 0) return n;
    // Default for gemini-2.5-flash: a small thinking budget (faithfulness on doctrinal nuance at ~5x less
    // cost/latency than unlimited thinking). Other models: provider default.
    return this.chatModel === "google/gemini-2.5-flash" ? 512 : null;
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
