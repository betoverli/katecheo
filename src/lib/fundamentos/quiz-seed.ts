/**
 * Hand-written seed quiz for Lesson 1 — the worked example Beto reviewed
 * and approved with the plan (quiz-exemplo-licao.md). Generation for L1
 * uses this instead of calling the model: zero gateway cost, and the
 * questions that ship in the pilot are the ones he evaluated (one option
 * reworded by a single word so the set passes the no-verbatim-quote
 * validation against the lesson's merged quote block). The answer key
 * was re-dealt to balanced positions (the example file clusters it on C
 * for readability). Validated by the same validateQuiz as model output
 * before it is stored.
 */
import type { QuizQuestion } from "./quiz";

export const QUIZ_SEED_L1_LESSON_KEY = "L1";

export const quizSeedL1: QuizQuestion[] = [
  {
    prompt: "Segundo a lição, falar sobre “o conselho de Deus” significa enxergar o quê?",
    options: [
      "As regras de conduta da igreja local",
      "A amplitude dos pensamentos de Deus",
      "As opiniões dos líderes sobre assuntos terrenos",
      "Os planos de Deus apenas para o futuro",
    ],
    correctIndex: 1,
    justification: "A lição define o tema logo na abertura da seção 1: conselho de Deus é a amplitude dos pensamentos dele.",
    blockIndex: 11,
    ref: null,
    difficulty: "easy",
  },
  {
    prompt: "Qual salmo a lição usa para mostrar a grandeza dos pensamentos de Deus?",
    options: ["Salmo 1", "Salmo 23", "Salmo 139", "Salmo 90"],
    correctIndex: 2,
    justification: "A lição abre com o Salmo 139 e volta a ele ao tratar da imensidão dos pensamentos de Deus.",
    blockIndex: 7,
    ref: "Sl 139",
    difficulty: "easy",
  },
  {
    prompt: "A que o salmista compara a tentativa de contar os pensamentos de Deus?",
    options: ["Às estrelas do céu", "Às gotas do oceano", "Às folhas das árvores", "Aos grãos de areia"],
    correctIndex: 3,
    justification: "A lição usa Sl 139:17-18 e a imagem da areia da praia para mostrar que essa contagem é impossível.",
    blockIndex: 12,
    ref: "Sl 139:17-18",
    difficulty: "easy",
  },
  {
    prompt: "Na linha do tempo, o conselho de Deus abrange:",
    options: [
      "A eternidade passada e a eternidade futura — antecede a criação e sucede o fim deste mundo",
      "Somente o período do Antigo Testamento",
      "Da criação do mundo até a volta de Jesus",
      "Apenas a vida de cada cristão",
    ],
    correctIndex: 0,
    justification: "A lição afirma que o conselho de Deus antecede a criação, sucede o fim deste mundo e engloba as duas eternidades.",
    blockIndex: 14,
    ref: null,
    difficulty: "medium",
  },
  {
    prompt: "Antes de subir aos céus, como Jesus apresentou de forma concisa a amplitude do conselho de Deus? (Mt 28:18-20)",
    options: [
      "Ordenando construir templos em todas as nações",
      "Nomeando os doze apóstolos como únicos mestres",
      "Ordenando fazer discípulos de todas as nações, batizando e ensinando a guardar tudo o que ele ensinou",
      "Prometendo voltar em poucos anos",
    ],
    correctIndex: 2,
    justification: "A lição aponta essa ordem como a síntese que Jesus deixou do conselho de Deus — e a chama de “uma ordem clara”.",
    blockIndex: 15,
    ref: "Mt 28:18-20",
    difficulty: "medium",
  },
  {
    prompt: "Quem a lição apresenta como o exemplo, no Novo Testamento, de alguém que obedeceu a essa ordem de Jesus?",
    options: ["Paulo", "Pedro", "João", "Tiago"],
    correctIndex: 0,
    justification: "Na seção “Obedecendo a ordem de Jesus”, a lição responde: “Sim, o apóstolo Paulo” — ele tomou o conselho de Deus como missão de vida.",
    blockIndex: 23,
    ref: null,
    difficulty: "easy",
  },
  {
    prompt: "Por quanto tempo Paulo ensinou o conselho de Deus ao grupo acompanhado no relato de Atos 20, usado na lição?",
    options: ["Três meses", "Três anos", "Um ano", "Sete anos"],
    correctIndex: 1,
    justification: "A tabela da lição abre com “TRÊS ANOS — CONTINUIDADE”, e a conclusão repete os três anos de ministério de Paulo ensinando todo o conselho.",
    blockIndex: 54,
    ref: null,
    difficulty: "easy",
  },
  {
    prompt: "A tabela da lição resume a ação ministerial de Paulo em cinco características. Qual das opções não está entre elas?",
    options: [
      "Intensidade — noite e dia",
      "Concentração — não cessou de admoestar",
      "Simplicidade — ensinar a cada um",
      "Rapidez — concluir a obra em poucos encontros",
    ],
    correctIndex: 3,
    justification: "As cinco são continuidade, intensidade, concentração, sacrifício (com lágrimas) e simplicidade — a lição destaca justamente que a ação de Paulo foi “paulatina e contínua”, não rápida.",
    blockIndex: 28,
    ref: null,
    difficulty: "hard",
  },
  {
    prompt: "Segundo a lição, Paulo preparava o rebanho ensinando todo o conselho de Deus também porque:",
    options: [
      "Viriam heresias sorrateiras e confusões na vida da igreja",
      "A igreja seria perseguida pelo Império Romano",
      "Os apóstolos estavam envelhecendo",
      "Era preciso arrecadar recursos para as viagens",
    ],
    correctIndex: 0,
    justification: "A lição diz que Paulo preparava o rebanho para heresias sorrateiras e confusões que iriam surgir na vida da igreja.",
    blockIndex: 36,
    ref: null,
    difficulty: "medium",
  },
  {
    prompt: "De acordo com a lição (Sl 1:1-2), bem-aventurado é o homem que:",
    options: [
      "Nunca conversa com pessoas de fora da igreja",
      "Não segue o conselho dos ímpios",
      "Memoriza toda a Lei de Moisés",
      "Não pede conselhos a ninguém",
    ],
    correctIndex: 1,
    justification: "A lição contrasta o conselho de Deus com o conselho dos ímpios e adverte contra assimilar o modo de vida de quem não teme a Deus.",
    blockIndex: 41,
    ref: "Sl 1:1-2",
    difficulty: "medium",
  },
  {
    prompt: "Segundo a lição (Rm 12:1-2), a transformação do cristão acontece:",
    options: [
      "Pela mudança de ambiente e de amizades",
      "Pelo esforço de esquecer o passado",
      "Pela renovação do entendimento — não se conformando com este mundo",
      "Pela frequência aos cultos",
    ],
    correctIndex: 2,
    justification: "A lição liga Rm 12:1-2 à mudança de mente — “nos pensamentos está, talvez, o maior campo de batalha”.",
    blockIndex: 44,
    ref: "Rm 12:1-2",
    difficulty: "medium",
  },
  {
    prompt: "Na conclusão, a lição define o conselho de Deus como:",
    options: [
      "Os conselhos que os pastores dão aos membros da igreja",
      "Um mistério que só os apóstolos conheceram",
      "Somente os Dez Mandamentos",
      "Tudo o que Deus ordenou, estabeleceu e deixou registrado para nosso ensino, correção e orientação",
    ],
    correctIndex: 3,
    justification: "A conclusão resume assim o tema — e fecha com a frase “O conselho de Deus é absoluto”.",
    blockIndex: 48,
    ref: null,
    difficulty: "hard",
  },
];

/** Seed questions for a lesson, or null when the lesson has no hand-written seed. */
export function quizSeedFor(lessonKey: string): QuizQuestion[] | null {
  return lessonKey === QUIZ_SEED_L1_LESSON_KEY ? quizSeedL1 : null;
}
