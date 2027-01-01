import assert from "node:assert/strict";
import { test } from "node:test";
import {
  balanceAnswerKey,
  cardPoints,
  generationBlockLine,
  longestVerbatimRun,
  longestVerbatimSpan,
  normalizeWords,
  quoteReferenceTail,
  repairFeedback,
  scoreAttempt,
  toPublicQuestion,
  validateQuiz,
  QUIZ_QUESTIONS_PER_LESSON,
  type QuizQuestion,
} from "./quiz.ts";
import { quizSeedFor, quizSeedL1 } from "./quiz-seed.ts";

function question(overrides: Partial<QuizQuestion> = {}): QuizQuestion {
  return {
    prompt: "Segundo a lição, o que significa permanecer firme?",
    options: [
      "Continuar confiando e obedecendo",
      "Desistir diante da pressão do mundo e abandonar por completo o ensino recebido",
      "Ignorar o ensino recebido",
      "Esperar sem fazer nada",
    ],
    correctIndex: 0,
    justification: "A lição liga firmeza à confiança que obedece.",
    blockIndex: 0,
    ref: null,
    difficulty: "medium",
    ...overrides,
  };
}

function validQuiz(): QuizQuestion[] {
  return Array.from({ length: QUIZ_QUESTIONS_PER_LESSON }, (_, i) =>
    question({ prompt: `Pergunta ${i + 1}: segundo a lição, o que significa permanecer firme?`, blockIndex: i }),
  );
}

const blocks = Array.from({ length: 60 }, (_, i) => ({
  kind: i === 8 ? "quote" : "paragraph",
  text:
    i === 8
      ? "Bem-aventurado o homem que não anda segundo o conselho dos ímpios, nem se detém no caminho dos pecadores."
      : `Conteúdo de ensino da lição, bloco ${i}: explicação, exemplos e aplicações do tema estudado.`,
}));

test("scoring: 10 per correct, streak bonus from the 3rd hit capped at +6", () => {
  assert.equal(cardPoints(0, true), 10);
  assert.equal(cardPoints(1, true), 10);
  assert.equal(cardPoints(2, true), 12); // 3rd consecutive
  assert.equal(cardPoints(3, true), 14);
  assert.equal(cardPoints(4, true), 16); // cap reached
  assert.equal(cardPoints(9, true), 16);
  assert.equal(cardPoints(5, false), 0);
});

test("scoring: a perfect run pays base + growing streak; a miss resets the streak", () => {
  const quiz = validQuiz();
  const allRight = scoreAttempt(quiz, quiz.map((q) => q.correctIndex), 0);
  assert.equal(allRight.correctCount, 12);
  assert.equal(allRight.completed, true);
  // 10+10+12+14+16*8 = 174
  assert.equal(allRight.points, 174);

  const answers = quiz.map((q) => q.correctIndex);
  answers[2] = (answers[2] + 1) % 4; // miss the 3rd: streak restarts
  const withMiss = scoreAttempt(quiz, answers, 0);
  assert.equal(withMiss.correctCount, 11);
  assert.equal(withMiss.points, 10 + 10 + 0 + 10 + 10 + 12 + 14 + 16 * 5);
});

test("scoring: completion cut is 9/12; re-attempts earn half", () => {
  const quiz = validQuiz();
  const nine = quiz.map((q, i) => (i < 9 ? q.correctIndex : (q.correctIndex + 1) % 4));
  const first = scoreAttempt(quiz, nine, 0);
  assert.equal(first.correctCount, 9);
  assert.equal(first.completed, true);
  const retry = scoreAttempt(quiz, nine, 1);
  assert.equal(retry.points, Math.floor(first.points / 2));
  assert.equal(retry.completed, true, "completion is about correct answers, not points");
  const eight = quiz.map((q, i) => (i < 8 ? q.correctIndex : (q.correctIndex + 1) % 4));
  assert.equal(scoreAttempt(quiz, eight, 0).completed, false);
  const blank = scoreAttempt(quiz, Array(12).fill(null), 0);
  assert.equal(blank.correctCount, 0);
});

test("public payload never carries the answer key or the justification", () => {
  const pub = toPublicQuestion(question());
  assert.equal("correctIndex" in pub, false);
  assert.equal("justification" in pub, false);
  assert.equal(pub.options.length, 4);
});

test("validation: a well-formed quiz anchored to real blocks passes", () => {
  assert.deepEqual(validateQuiz(validQuiz(), blocks), []);
});

test("validation: count, anchors and duplicates are enforced", () => {
  const short = validQuiz().slice(0, 11);
  assert.ok(validateQuiz(short, blocks).some((i) => i.rule === "count"));
  const badAnchor = validQuiz();
  badAnchor[3] = question({ blockIndex: 999 });
  assert.ok(validateQuiz(badAnchor, blocks).some((i) => i.rule === "anchor" && i.question === 3));
  const dup = validQuiz();
  dup[0] = question({ options: ["Igual", "Igual", "Outra", "Mais uma"] });
  assert.ok(validateQuiz(dup, blocks).some((i) => i.rule === "options"));
});

test("validation: the Bible rule rejects verbatim runs from quote blocks only", () => {
  // 7 consecutive words copied from the quote block (block 8) → rejected.
  const copying = validQuiz();
  copying[0] = question({
    prompt: "Complete: bem-aventurado o homem que não anda segundo o conselho dos ímpios é quem…",
    options: ["Permanece no ensino", "Segue a multidão", "Ignora a lição", "Desiste cedo"],
  });
  assert.ok(validateQuiz(copying, blocks).some((i) => i.rule === "bible-verbatim"));
  // A short reference-style mention (≤ 6 copied words) is fine.
  const mentioning = validQuiz();
  mentioning[0] = question({
    prompt: "De acordo com a lição, o que o bem-aventurado evita seguir?",
    options: ["O conselho dos ímpios", "O ensino dos apóstolos", "A orientação dos pastores", "O exemplo dos antigos"],
  });
  assert.deepEqual(validateQuiz(mentioning, blocks), []);
  // The same words in a NON-quote block are lesson prose, not Scripture.
  assert.equal(
    longestVerbatimRun("bem-aventurado o homem que não anda segundo o conselho", [
      "texto qualquer sem relação alguma com a frase",
    ]),
    0,
  );
});

test("validation: a systematically-longest correct option is rejected", () => {
  const quiz = Array.from({ length: QUIZ_QUESTIONS_PER_LESSON }, (_, i) =>
    question({
      prompt: `Pergunta ${i + 1} sobre o tema da lição?`,
      options: [
        "Uma resposta correta bem mais longa e detalhada que todas as outras alternativas juntas",
        "Curta",
        "Breve",
        "Simples",
      ],
      blockIndex: i,
    }),
  );
  const issues = validateQuiz(quiz, blocks);
  assert.ok(issues.some((i) => i.rule === "lengths"));
});

test("answer-key balancing spreads positions and preserves the correct text", () => {
  const quiz = validQuiz(); // every correctIndex starts at 0
  const balanced = balanceAnswerKey(quiz, "L2:pt");
  const counts = [0, 0, 0, 0];
  balanced.forEach((q, i) => {
    counts[q.correctIndex]++;
    assert.equal(q.options[q.correctIndex], quiz[i].options[quiz[i].correctIndex]);
    assert.deepEqual([...q.options].sort(), [...quiz[i].options].sort(), "options are a permutation");
  });
  assert.ok(Math.max(...counts) - Math.min(...counts) <= 1, `positions balanced: ${counts}`);
  // Deterministic: same seed, same result.
  assert.deepEqual(balanceAnswerKey(quiz, "L2:pt"), balanced);
});

test("verbatim span: returns the exact copied words for the repair feedback", () => {
  const quote = "Bem-aventurado o homem que não anda segundo o conselho dos ímpios, nem se detém no caminho dos pecadores.";
  const span = longestVerbatimSpan("Complete: bem-aventurado o homem que não anda segundo o conselho dos ímpios é quem…", [quote]);
  assert.ok(span);
  // 12 normalized words: the hyphen in "bem-aventurado" splits into two.
  assert.equal(span.run, 12);
  assert.equal(span.span, "bem aventurado o homem que não anda segundo o conselho dos ímpios");
  assert.equal(longestVerbatimSpan("Uma pergunta sem relação com a passagem.", [quote]), null);
  assert.equal(longestVerbatimSpan("Qualquer texto", []), null);
});

test("quote shielding: the generation prompt never carries quote text, only the reference", () => {
  const quoteBlock = {
    kind: "quote",
    text: "É-me dado todo o poder no céu e na terra. Portanto ide, fazei discípulos de todas as nações. Mt 28:18-20",
    refs: [{ text: "Mt 28:18-20" }],
  };
  const line = generationBlockLine(quoteBlock, 8);
  assert.ok(line.startsWith("[8] (quote)"), "index and kind preserved for anchoring");
  assert.ok(!line.includes("discípulos de todas") && !line.includes("poder no céu e na terra"), "quote text must not reach the model");
  assert.ok(line.includes("Mt 28:18-20"), "the reference survives as a label");
  // Without located refs, the trailing reference of the text is used.
  const noRefs = generationBlockLine({ kind: "quote", text: quoteBlock.text }, 3);
  assert.ok(noRefs.includes("Mt 28:18-20"));
  assert.ok(!noRefs.includes("poder no céu"));
  // Teaching blocks pass through (truncated) as before.
  const teaching = generationBlockLine({ kind: "paragraph", text: "  A lição   ensina que…  " }, 2);
  assert.equal(teaching, "[2] (paragraph) A lição ensina que…");
});

test("quoteReferenceTail extracts the trailing reference and nothing else", () => {
  assert.equal(quoteReferenceTail("…conselho de Deus. At 20:20, 27, 31"), "At 20:20, 27, 31");
  assert.equal(quoteReferenceTail("…na terra. Mt 28:18-20"), "Mt 28:18-20");
  assert.equal(quoteReferenceTail("Um parágrafo de ensino sem referência alguma no fim da frase."), null);
});

test("repair feedback quotes the copied span and the length numbers", () => {
  const copying = question({
    prompt: "Complete: bem-aventurado o homem que não anda segundo o conselho dos ímpios é quem…",
    options: ["Permanece no ensino", "Segue a multidão", "Ignora a lição", "Desiste cedo"],
  });
  const issues = validateQuiz([copying, ...validQuiz().slice(1)], blocks).filter((i) => i.question === 0);
  assert.ok(issues.some((i) => i.rule === "bible-verbatim"));
  const lines = repairFeedback(issues, copying, blocks);
  assert.ok(
    lines.some((l) => l.includes("bem aventurado o homem que não anda segundo o conselho dos ímpios")),
    `feedback must name the span, got: ${lines.join(" | ")}`,
  );
  const longCorrect = question({
    options: [
      "Uma resposta correta bem mais longa e detalhada que todas as outras alternativas juntas aqui",
      "Curta",
      "Breve",
      "Simples",
    ],
  });
  const lengthIssues = validateQuiz([longCorrect, ...validQuiz().slice(1)], blocks).filter(
    (i) => i.question === 0 && i.rule === "lengths",
  );
  assert.ok(lengthIssues.length > 0);
  const lengthLines = repairFeedback(lengthIssues, longCorrect, blocks);
  assert.ok(lengthLines.some((l) => l.includes("caracteres")), "length feedback carries the numbers");
});

test("normalizeWords strips accents, case and punctuation", () => {
  assert.deepEqual(normalizeWords("Não Sede CONFORMADOS, irmãos!"), ["nao", "sede", "conformados", "irmaos"]);
});

// The real L1 blocks (kinds + the six quote blocks verbatim from the
// apostila extraction; other blocks paraphrased — only quotes feed the
// verbatim rule and only indices feed the anchor rule).
const l1QuoteTexts: Record<number, string> = {
  8: "E quão preciosos me são, ó Deus, os teus pensamentos! Quão grandes são as somas deles! Se as contasse, seriam em maior número do que a areia; quando acordo ainda estou contigo. Sl 139:17,18",
  16: "E, chegando-se Jesus, falou-lhes, dizendo: É-me dado todo o poder no céu e na terra. Portanto ide, fazei discípulos de todas as nações, batizando-os em nome do Pai, e do Filho, e do Espírito Santo; Ensinando-os a guardar todas as coisas que eu vos tenho mandado; e eis que eu estou convosco todos os dias, até a consumação dos séculos. Amém. Mt 28:18-20",
  24: "Como nada, que útil seja, deixei de vos anunciar, e ensinar publicamente e pelas casas... Porque nunca deixei de vos anunciar todo o conselho de Deus. Portanto, vigiai, lembrando-vos de que durante três anos, não cessei, noite e dia, de admoestar com lágrimas a cada um de vós. At 20:20, 27, 31",
  31: "Toda a Escritura é divinamente inspirada, e proveitosa para ensinar, para redargüir, para corrigir, para instruir em justiça; Para que o homem de Deus seja perfeito, e perfeitamente instruído para toda a boa obra. 2 Tm 3:16,17 Bem-aventurado o homem que não anda segundo o conselho dos ímpios, nem se detém no caminho dos pecadores, nem se assenta na roda dos escarnecedores. Antes tem o seu prazer na lei do Senhor, e na sua lei medita de dia e de noite. Sl 1:1-2",
  37: "Rogo-vos, pois, irmãos, pela compaixão de Deus, que apresenteis os vossos corpos em sacrifício vivo, santo e agradável a Deus, que é o vosso culto racional. E não sede conformados com este mundo, mas sede transformados pela renovação do vosso entendimento, para que experimenteis qual seja a boa, agradável, e perfeita vontade de Deus. Rm 12:1-2",
  59: "Que Deus nos abençoe a buscar e conhecer um pouco mais do conselho dele. Que venhamos a nos encher desta verdade, para que tenhamos pensamentos transformados à luz da verdade, à luz da Palavra de Deus.",
};
const l1Blocks = Array.from({ length: 60 }, (_, i) => ({
  kind: l1QuoteTexts[i] ? "quote" : i === 28 ? "table" : "paragraph",
  text: l1QuoteTexts[i] ?? `Bloco ${i} da Lição 1 (ensino em prosa).`,
}));

test("the approved L1 seed validates against the real L1 blocks", () => {
  assert.equal(quizSeedL1.length, QUIZ_QUESTIONS_PER_LESSON);
  assert.deepEqual(validateQuiz(quizSeedL1, l1Blocks), []);
  assert.equal(quizSeedFor("L1"), quizSeedL1);
  assert.equal(quizSeedFor("L2"), null);
  const counts = [0, 0, 0, 0];
  quizSeedL1.forEach((q) => counts[q.correctIndex]++);
  assert.deepEqual(counts, [3, 3, 3, 3], "seed answer key is balanced");
});
