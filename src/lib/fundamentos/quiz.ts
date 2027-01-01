/**
 * Fundamentos lesson quiz — pure rules (no I/O, unit-tested with fakes).
 *
 * The plan (quiz-fundamentos-plano.md, board idea #6): 12 multiple-choice
 * cards per lesson, generated from the lesson's own PDF blocks, validated
 * before they are stored, scored on the server. Two invariants live here:
 *
 *  1. The app never displays Bible text. Questions test what the LESSON
 *     teaches (paraphrase + a short reference like "Mt 28:18-20"), never a
 *     verbatim quote: `findVerbatimQuoteRun` rejects any question/option
 *     sharing a run of more than MAX_QUOTE_RUN_WORDS consecutive words with
 *     a `quote` block of the lesson.
 *  2. Every correct answer is anchored to a real block of the lesson
 *     (`blockIndex`), so a reviewer can check it against the apostila.
 *
 * Scoring (plan §6): 10 points per correct answer; a streak of consecutive
 * correct answers pays +2 per step from the 3rd on, capped at +6 per card.
 * Re-attempts of a lesson earn half (the progress row keeps the best).
 */

export const QUIZ_QUESTIONS_PER_LESSON = 12;
export const QUIZ_OPTIONS_PER_QUESTION = 4;
/** Completion cut: ≥ 9 of 12 (75%). */
export const QUIZ_PASS_CORRECT = 9;
export const QUIZ_POINTS_PER_CORRECT = 10;
/** Verbatim-run limit against quote blocks (plan §2: ~6 words). */
export const MAX_QUOTE_RUN_WORDS = 6;

export type QuizDifficulty = "easy" | "medium" | "hard";

export type QuizQuestion = {
  prompt: string;
  options: string[];
  /** Index into `options` (0-based). Server-only: never sent to the client before an attempt. */
  correctIndex: number;
  /** One-line justification tied to the lesson content, shown after answering. */
  justification: string;
  /** Index of the lesson block the correct answer is anchored to. */
  blockIndex: number;
  /** Short Bible reference ("Mt 28:18-20") rendered as a pill, or null. Never Bible text. */
  ref: string | null;
  difficulty: QuizDifficulty;
};

/** What the client may see before answering: everything except the answer key. */
export type QuizQuestionPublic = Omit<QuizQuestion, "correctIndex" | "justification">;

export function toPublicQuestion(q: QuizQuestion): QuizQuestionPublic {
  return {
    prompt: q.prompt,
    options: q.options,
    blockIndex: q.blockIndex,
    ref: q.ref,
    difficulty: q.difficulty,
  };
}

// ---------------------------------------------------------------------------
// Scoring
// ---------------------------------------------------------------------------

/** Points for one card: base + streak bonus (from the 3rd consecutive hit, +2/step, cap +6). */
export function cardPoints(streakBefore: number, correct: boolean): number {
  if (!correct) return 0;
  const streak = streakBefore + 1;
  const bonus = streak >= 3 ? Math.min(2 * (streak - 2), 6) : 0;
  return QUIZ_POINTS_PER_CORRECT + bonus;
}

export type QuizScore = {
  correctCount: number;
  /** Full-value points for this attempt, before any re-attempt halving. */
  points: number;
  completed: boolean;
  /** Per-question correctness, in question order. */
  perQuestion: boolean[];
};

/**
 * Score an attempt. `answers[i]` is the chosen option index for question i
 * (null/-1 = unanswered, counts as wrong). `priorAttempts` > 0 halves the
 * points (plan §6: redoing a lesson is worth half, personal record only).
 */
export function scoreAttempt(
  questions: QuizQuestion[],
  answers: Array<number | null>,
  priorAttempts: number,
): QuizScore {
  let streak = 0;
  let points = 0;
  const perQuestion = questions.map((q, i) => {
    const chosen = answers[i];
    const correct = typeof chosen === "number" && chosen === q.correctIndex;
    points += cardPoints(streak, correct);
    streak = correct ? streak + 1 : 0;
    return correct;
  });
  if (priorAttempts > 0) points = Math.floor(points / 2);
  const correctCount = perQuestion.filter(Boolean).length;
  return { correctCount, points, completed: correctCount >= QUIZ_PASS_CORRECT, perQuestion };
}

// ---------------------------------------------------------------------------
// Validation (plan §3) — a generated quiz is stored only if this returns [].
// ---------------------------------------------------------------------------

/** Lowercase, strip accents/punctuation, split into words. */
export function normalizeWords(text: string): string[] {
  return text
    .toLowerCase()
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/[^a-z0-9\s]/g, " ")
    .split(/\s+/)
    .filter(Boolean);
}

/**
 * Longest run of consecutive words of `text` that also appears consecutively
 * in any of `quoteTexts`. Used to enforce the no-verbatim-Bible-text rule
 * against the lesson's quote blocks.
 */
export function longestVerbatimRun(text: string, quoteTexts: string[]): number {
  const words = normalizeWords(text);
  if (!words.length || !quoteTexts.length) return 0;
  let best = 0;
  for (const quote of quoteTexts) {
    const qw = normalizeWords(quote);
    if (!qw.length) continue;
    // Longest common consecutive-word run (DP over word arrays; both sides
    // are short — a question/option vs one quote block).
    let prev = new Array<number>(qw.length + 1).fill(0);
    for (let i = 1; i <= words.length; i++) {
      const cur = new Array<number>(qw.length + 1).fill(0);
      for (let j = 1; j <= qw.length; j++) {
        if (words[i - 1] === qw[j - 1]) {
          cur[j] = prev[j - 1] + 1;
          if (cur[j] > best) best = cur[j];
        }
      }
      prev = cur;
    }
  }
  return best;
}

/**
 * The longest verbatim run of `text` against the quote blocks, WITH the
 * copied span itself (original spelling) — the repair feedback quotes the
 * span back to the model ("you copied these exact words — rephrase"), the
 * same escalate-with-evidence move as the translation salvage (PRs
 * #185–#188). Returns null when there is no run at all.
 */
export function longestVerbatimSpan(
  text: string,
  quoteTexts: string[],
): { run: number; span: string } | null {
  // Word tokens of the ORIGINAL text (accents kept for the span), each with
  // its normalized form for comparison — the same normalization the
  // validator applies, so the span lines up with the rule that fired.
  const tokens: Array<{ raw: string; norm: string }> = [];
  for (const raw of text.match(/[\p{L}\p{N}]+/gu) ?? []) {
    const norm = raw
      .toLowerCase()
      .normalize("NFD")
      .replace(/[̀-ͯ]/g, "");
    if (norm) tokens.push({ raw, norm });
  }
  if (!tokens.length || !quoteTexts.length) return null;
  let best = 0;
  let bestEnd = -1;
  for (const quote of quoteTexts) {
    const qw = normalizeWords(quote);
    if (!qw.length) continue;
    let prev = new Array<number>(qw.length + 1).fill(0);
    for (let i = 1; i <= tokens.length; i++) {
      const cur = new Array<number>(qw.length + 1).fill(0);
      for (let j = 1; j <= qw.length; j++) {
        if (tokens[i - 1].norm === qw[j - 1]) {
          cur[j] = prev[j - 1] + 1;
          if (cur[j] > best) {
            best = cur[j];
            bestEnd = i - 1;
          }
        }
      }
      prev = cur;
    }
  }
  if (!best || bestEnd < 0) return null;
  return { run: best, span: tokens.slice(bestEnd - best + 1, bestEnd + 1).map((t) => t.raw).join(" ") };
}

/**
 * Best-effort trailing Bible reference of a quote block's text ("… Mt
 * 28:18-20"). Only used to LABEL a shielded quote in the generation prompt
 * when the block carries no located refs; never shown to users.
 */
export function quoteReferenceTail(text: string): string | null {
  const tail = text.trim().slice(-48);
  const m = tail.match(
    /((?:[123]\s+)?[A-ZÀ-Þ][\p{L}]{0,3}\.?\s+\d{1,3}[:.]\d{1,3}(?:\s*[-–]\s*\d{1,3})?(?:\s*,\s*\d{1,3}(?:\s*[-–]\s*\d{1,3})?)*)\s*$/u,
  );
  return m ? m[1].replace(/\s+/g, " ").trim() : null;
}

/**
 * One lesson block as the quiz generator sees it. Quote blocks are
 * PARAPHRASE-SHIELDED: their text never enters the prompt (only the
 * reference survives, as a label), so the model cannot copy Scripture it
 * never saw — questions anchor on the lesson's teaching blocks around the
 * passage instead. Indices are preserved, so anchors stay valid. Every
 * other kind keeps the established truncated-text line.
 */
export function generationBlockLine(
  block: { kind: string; text: string; refs?: Array<{ text: string }> },
  index: number,
): string {
  if (block.kind === "quote") {
    const ref = block.refs?.length
      ? block.refs[block.refs.length - 1].text
      : quoteReferenceTail(block.text ?? "");
    return (
      `[${index}] (quote) [citação da Escritura — texto omitido de propósito (blindagem): ` +
      `nunca copie nem parafraseie de perto esta passagem; a lição a discute, pergunte sobre o ensino em torno dela` +
      `${ref ? `; referência: ${ref}` : ""}]`
    );
  }
  const text = (block.text ?? "").replace(/\s+/g, " ").trim().slice(0, 500);
  return `[${index}] (${block.kind}) ${text}`;
}

/**
 * Repair feedback for ONE rejected question: the validator's issues for
 * that question, enriched with the exact copied span for the Bible rule
 * (recomputed, so the model sees the words it must not repeat) and with
 * numeric length guidance. Pure — the server salvage feeds these lines to
 * a single-question rewrite; the validator itself is never loosened.
 */
export function repairFeedback(
  issues: QuizValidationIssue[],
  question: QuizQuestion,
  blocks: Array<{ kind: string; text: string }>,
): string[] {
  const lines: string[] = [];
  const quoteTexts = blocks.filter((b) => b.kind === "quote").map((b) => b.text);
  const fields: Array<[string, string]> = [
    ["o enunciado", question.prompt],
    ...question.options.map((o, j): [string, string] => [`a alternativa ${j + 1}`, o]),
    ["a justificativa", question.justification],
  ];
  for (const [label, text] of fields) {
    if (!text) continue;
    const span = longestVerbatimSpan(text, quoteTexts);
    if (span && span.run > MAX_QUOTE_RUN_WORDS) {
      lines.push(
        `${label} copiou literalmente ${span.run} palavras seguidas de uma citação bíblica: "${span.span}" — reescreva com palavras totalmente diferentes, testando o ENSINO da lição, nunca o texto da passagem`,
      );
    }
  }
  for (const issue of issues) {
    if (issue.rule === "bible-verbatim") continue; // covered above, with the span
    if (issue.rule === "lengths") {
      const correctLen = question.options[question.correctIndex]?.length ?? 0;
      const maxDistractor = Math.max(
        0,
        ...question.options.filter((_, j) => j !== question.correctIndex).map((o) => o.length),
      );
      lines.push(
        `equilibre os comprimentos: a correta tem ${correctLen} caracteres e a distratora mais longa tem ${maxDistractor}; a correta deve ficar entre ~0,4× e ~1,5× da distratora mais longa — encurte a correta ao essencial e alongue as distratoras com detalhes plausíveis do mesmo nível`,
      );
      continue;
    }
    lines.push(issue.detail);
  }
  return lines;
}

export type QuizValidationIssue = { question: number | null; rule: string; detail: string };

/**
 * Validate a full quiz against the lesson it was generated from.
 * `blocks` are the lesson's canonical Portuguese blocks (kind + text);
 * quote blocks feed the verbatim rule, every block feeds the anchor rule.
 */
export function validateQuiz(
  questions: QuizQuestion[],
  blocks: Array<{ kind: string; text: string }>,
): QuizValidationIssue[] {
  const issues: QuizValidationIssue[] = [];
  if (questions.length !== QUIZ_QUESTIONS_PER_LESSON) {
    issues.push({
      question: null,
      rule: "count",
      detail: `expected ${QUIZ_QUESTIONS_PER_LESSON} questions, got ${questions.length}`,
    });
  }
  const quoteTexts = blocks.filter((b) => b.kind === "quote").map((b) => b.text);
  let correctIsLongest = 0;
  questions.forEach((q, i) => {
    const at = (rule: string, detail: string) => issues.push({ question: i, rule, detail });
    if (!q.prompt?.trim()) at("prompt", "empty prompt");
    if (!Array.isArray(q.options) || q.options.length !== QUIZ_OPTIONS_PER_QUESTION) {
      at("options", `expected ${QUIZ_OPTIONS_PER_QUESTION} options, got ${q.options?.length ?? 0}`);
      return;
    }
    if (q.options.some((o) => !o?.trim())) at("options", "empty option");
    if (new Set(q.options.map((o) => o.trim().toLowerCase())).size !== q.options.length) {
      at("options", "duplicate options");
    }
    if (!Number.isInteger(q.correctIndex) || q.correctIndex < 0 || q.correctIndex >= q.options.length) {
      at("correctIndex", `out of range: ${q.correctIndex}`);
      return;
    }
    if (!q.justification?.trim()) at("justification", "empty justification");
    if (!Number.isInteger(q.blockIndex) || q.blockIndex < 0 || q.blockIndex >= blocks.length) {
      at("anchor", `blockIndex ${q.blockIndex} does not exist (${blocks.length} blocks)`);
    }
    // Bible rule: no verbatim run from a quote block in the prompt or options.
    for (const [label, text] of [["prompt", q.prompt], ...q.options.map((o, j) => [`option ${j}`, o] as const)]) {
      const run = longestVerbatimRun(text, quoteTexts);
      if (run > MAX_QUOTE_RUN_WORDS) {
        at("bible-verbatim", `${label} copies ${run} consecutive words from a quote block`);
      }
    }
    // Plausible option lengths: the correct one must not dwarf/be dwarfed by
    // the distractors, and must not be systematically the longest.
    const correctLen = q.options[q.correctIndex].length;
    const distractorLens = q.options.filter((_, j) => j !== q.correctIndex).map((o) => o.length);
    const maxDistractor = Math.max(...distractorLens);
    if (maxDistractor > 0 && (correctLen > 2.5 * maxDistractor || correctLen < 0.3 * maxDistractor)) {
      at("lengths", `correct option length ${correctLen} vs longest distractor ${maxDistractor}`);
    }
    if (distractorLens.every((l) => correctLen > l)) correctIsLongest++;
  });
  if (questions.length && correctIsLongest > Math.ceil(questions.length * 0.6)) {
    issues.push({
      question: null,
      rule: "lengths",
      detail: `correct option is the longest in ${correctIsLongest}/${questions.length} questions`,
    });
  }
  return issues;
}

// ---------------------------------------------------------------------------
// Option shuffling — generated quizzes tend to cluster the correct answer;
// redistribute positions deterministically (seeded by the lesson key) so a
// stored quiz has a balanced answer key.
// ---------------------------------------------------------------------------

/** Small deterministic PRNG (mulberry32) — same seed, same shuffle, everywhere. */
export function seededRandom(seed: string): () => number {
  let h = 2166136261;
  for (let i = 0; i < seed.length; i++) {
    h ^= seed.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  let a = h >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/**
 * Re-deal each question's options so the correct answers land on a balanced
 * spread of positions (as even as the count allows), shuffled within the
 * question. Returns new question objects; inputs are not mutated.
 */
export function balanceAnswerKey(questions: QuizQuestion[], seed: string): QuizQuestion[] {
  const rand = seededRandom(seed);
  const positions: number[] = [];
  for (let i = 0; i < questions.length; i++) positions.push(i % QUIZ_OPTIONS_PER_QUESTION);
  // Fisher–Yates with the seeded PRNG.
  for (let i = positions.length - 1; i > 0; i--) {
    const j = Math.floor(rand() * (i + 1));
    [positions[i], positions[j]] = [positions[j], positions[i]];
  }
  return questions.map((q, i) => {
    const target = positions[i];
    if (target === q.correctIndex) return q;
    const options = [...q.options];
    const [correct] = options.splice(q.correctIndex, 1);
    options.splice(target, 0, correct);
    return { ...q, options, correctIndex: target };
  });
}
