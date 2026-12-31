import type { Locale } from "@/lib/bible/books";

export const BADGE_IDS = [
  "plan_1",
  "plan_3",
  "plan_5",
  "plan_10",
  "days_7",
  "days_30",
  "days_100",
  "invite_1",
  "invite_3",
  "invite_5",
  "invite_10",
  "list_1",
  "list_5",
  "share_1",
  "quiz_l1",
  "quiz_l2",
  "quiz_l3",
  "quiz_l4",
  "quiz_l5",
  "quiz_cycle_1",
] as const;

export type BadgeId = (typeof BADGE_IDS)[number];

export const BADGE_COPY: Record<
  BadgeId,
  { names: Record<Locale, string>; hints: Record<Locale, string> }
> = {
  plan_1: {
    names: { pt: "Primeira pedra", en: "First stone", es: "Primera piedra" },
    hints: { pt: "Complete 1 plano de leitura.", en: "Finish 1 reading plan.", es: "Termina 1 plan de lectura." },
  },
  plan_3: {
    names: { pt: "Tríplice corda", en: "Threefold cord", es: "Cuerda triple" },
    hints: { pt: "Complete 3 planos.", en: "Finish 3 plans.", es: "Termina 3 planes." },
  },
  plan_5: {
    names: { pt: "Cinco pães", en: "Five loaves", es: "Cinco panes" },
    hints: { pt: "Complete 5 planos.", en: "Finish 5 plans.", es: "Termina 5 planes." },
  },
  plan_10: {
    names: { pt: "Dez talentos", en: "Ten talents", es: "Diez talentos" },
    hints: { pt: "Complete 10 planos.", en: "Finish 10 plans.", es: "Termina 10 planes." },
  },
  days_7: {
    names: { pt: "Sétimo dia", en: "Seventh day", es: "Séptimo día" },
    hints: { pt: "Marque 7 dias de leitura.", en: "Check off 7 reading days.", es: "Marca 7 días de lectura." },
  },
  days_30: {
    names: { pt: "Maná", en: "Manna", es: "Maná" },
    hints: { pt: "Marque 30 dias de leitura.", en: "Check off 30 reading days.", es: "Marca 30 días de lectura." },
  },
  days_100: {
    names: { pt: "Cem ovelhas", en: "A hundred sheep", es: "Cien ovejas" },
    hints: { pt: "Marque 100 dias de leitura.", en: "Check off 100 reading days.", es: "Marca 100 días de lectura." },
  },
  invite_1: {
    names: { pt: "Dois ou três", en: "Two or three", es: "Dos o tres" },
    hints: {
      pt: "Um amigo entra num plano com você.",
      en: "A friend joins a plan with you.",
      es: "Un amigo entra a un plan contigo.",
    },
  },
  invite_3: {
    names: { pt: "Mesa posta", en: "The table", es: "Mesa puesta" },
    hints: { pt: "3 amigos aceitam o convite.", en: "3 friends accept the invite.", es: "3 amigos aceptan la invitación." },
  },
  invite_5: {
    names: { pt: "Pães e peixes", en: "Loaves and fish", es: "Panes y peces" },
    hints: { pt: "5 amigos aceitam o convite.", en: "5 friends accept the invite.", es: "5 amigos aceptan la invitación." },
  },
  invite_10: {
    names: { pt: "Nuvem", en: "The cloud", es: "Nube" },
    hints: { pt: "10 amigos aceitam o convite.", en: "10 friends accept the invite.", es: "10 amigos aceptan la invitación." },
  },
  list_1: {
    names: { pt: "O caderno", en: "The notebook", es: "El cuaderno" },
    hints: { pt: "Crie uma coleção.", en: "Create a collection.", es: "Crea una colección." },
  },
  list_5: {
    names: { pt: "O tesouro", en: "The treasury", es: "El tesoro" },
    hints: { pt: "Crie 5 coleções.", en: "Create 5 collections.", es: "Crea 5 colecciones." },
  },
  share_1: {
    names: { pt: "O semeador", en: "The sower", es: "El sembrador" },
    hints: { pt: "Compartilhe uma coleção.", en: "Share a collection.", es: "Comparte una colección." },
  },
  quiz_l1: {
    names: { pt: "O conselho de Deus", en: "The Counsel of God", es: "El consejo de Dios" },
    hints: {
      pt: "Conclua o quiz da Lição 1 com pelo menos 9 acertos.",
      en: "Finish the Lesson 1 quiz with at least 9 correct answers.",
      es: "Completa el quiz de la Lección 1 con al menos 9 aciertos.",
    },
  },
  quiz_l2: {
    names: { pt: "Aprender, crescer e servir", en: "Learn, Grow and Serve", es: "Aprender, crecer y servir" },
    hints: {
      pt: "Conclua o quiz da Lição 2 com pelo menos 9 acertos.",
      en: "Finish the Lesson 2 quiz with at least 9 correct answers.",
      es: "Completa el quiz de la Lección 2 con al menos 9 aciertos.",
    },
  },
  quiz_l3: {
    names: { pt: "Por que Jesus veio ao mundo?", en: "Why Did Jesus Come into the World?", es: "¿Por qué vino Jesús al mundo?" },
    hints: {
      pt: "Conclua o quiz da Lição 3 com pelo menos 9 acertos.",
      en: "Finish the Lesson 3 quiz with at least 9 correct answers.",
      es: "Completa el quiz de la Lección 3 con al menos 9 aciertos.",
    },
  },
  quiz_l4: {
    names: { pt: "O nascimento da igreja", en: "The Birth of the Church", es: "El nacimiento de la iglesia" },
    hints: {
      pt: "Conclua o quiz da Lição 4 com pelo menos 9 acertos.",
      en: "Finish the Lesson 4 quiz with at least 9 correct answers.",
      es: "Completa el quiz de la Lección 4 con al menos 9 aciertos.",
    },
  },
  quiz_l5: {
    names: { pt: "Porta, caminho e alvo", en: "Door, Path and Goal", es: "Puerta, camino y meta" },
    hints: {
      pt: "Conclua o quiz da Lição 5 com pelo menos 9 acertos.",
      en: "Finish the Lesson 5 quiz with at least 9 correct answers.",
      es: "Completa el quiz de la Lección 5 con al menos 9 aciertos.",
    },
  },
  quiz_cycle_1: {
    names: { pt: "Temas Panorâmicos", en: "Panoramic Themes", es: "Temas panorámicos" },
    hints: {
      pt: "Conclua os quizzes de todas as lições do Ciclo 1.",
      en: "Finish the quizzes of every Cycle 1 lesson.",
      es: "Completa los quizzes de todas las lecciones del Ciclo 1.",
    },
  },
};

/** Lesson key → the badge its quiz awards (quiz pilot scope: Ciclo 1). */
export const QUIZ_LESSON_BADGE_BY_LESSON: Record<string, BadgeId> = {
  L1: "quiz_l1",
  L2: "quiz_l2",
  L3: "quiz_l3",
  L4: "quiz_l4",
  L5: "quiz_l5",
};

export const QUIZ_CYCLE_1_BADGE_ID: BadgeId = "quiz_cycle_1";

/**
 * Quiz badges earned from server-side quiz progress: one per completed
 * lesson quiz (completion = ≥9/12, as recorded in fund_quiz_progress),
 * plus the Ciclo 1 badge when every lesson of the cycle is completed.
 * Pure derivation — callers supply the facts read from the database;
 * nothing here trusts a client claim.
 */
export function quizBadgesEarned(
  completedLessonKeys: Iterable<string>,
  cycle1LessonKeys: readonly string[],
): BadgeId[] {
  const done = new Set(completedLessonKeys);
  const out: BadgeId[] = [];
  for (const [lessonKey, badgeId] of Object.entries(QUIZ_LESSON_BADGE_BY_LESSON)) {
    if (done.has(lessonKey)) out.push(badgeId);
  }
  if (cycle1LessonKeys.length > 0 && cycle1LessonKeys.every((key) => done.has(key))) {
    out.push(QUIZ_CYCLE_1_BADGE_ID);
  }
  return out;
}

/** One fund_quiz_progress fact (a single user+lesson+locale row). */
export type QuizProgressFact = {
  lessonKey: string;
  completed: boolean;
  /** ISO timestamp of the first completion, when recorded. */
  completedAt: string | null;
  /** Best correct answers ever scored on the lesson (of 12). */
  bestCorrect: number;
};

/** One cell of the profile badge grid: every quiz badge, earned or not. */
export type QuizBadgeGridEntry = {
  id: BadgeId;
  /** Lesson the badge belongs to; null for the cycle badge. */
  lessonKey: string | null;
  earned: boolean;
  /** When the badge was earned (ISO); null while unearned. For the cycle
   * badge, the moment the last lesson of the cycle was completed. */
  earnedAt: string | null;
  /** Best correct answers behind the badge; null while unearned. For the
   * cycle badge, the sum of the cycle lessons' bests. */
  bestCorrect: number | null;
};

/**
 * The full badge grid for a profile: one entry per quiz lesson badge plus
 * the cycle badge, ALWAYS present (unearned entries are dimmed client-side).
 * Facts are the user's server-scored progress rows (one per locale — they
 * are aggregated here: best score wins, earliest completion dates the
 * badge). Pure derivation, same trust rules as quizBadgesEarned.
 */
export function quizBadgeGrid(
  facts: Iterable<QuizProgressFact>,
  cycle1LessonKeys: readonly string[],
): QuizBadgeGridEntry[] {
  const byLesson = new Map<string, { completed: boolean; completedAt: string | null; bestCorrect: number }>();
  for (const fact of facts) {
    const prev = byLesson.get(fact.lessonKey);
    let completedAt = prev?.completedAt ?? null;
    if (fact.completed && fact.completedAt && (!completedAt || fact.completedAt < completedAt)) {
      completedAt = fact.completedAt;
    }
    byLesson.set(fact.lessonKey, {
      completed: (prev?.completed ?? false) || fact.completed,
      completedAt,
      bestCorrect: Math.max(prev?.bestCorrect ?? 0, fact.bestCorrect),
    });
  }

  const out: QuizBadgeGridEntry[] = [];
  for (const [lessonKey, badgeId] of Object.entries(QUIZ_LESSON_BADGE_BY_LESSON)) {
    const agg = byLesson.get(lessonKey);
    const earned = agg?.completed ?? false;
    out.push({
      id: badgeId,
      lessonKey,
      earned,
      earnedAt: earned ? agg?.completedAt ?? null : null,
      bestCorrect: earned ? agg?.bestCorrect ?? 0 : null,
    });
  }

  const cycleAggs = cycle1LessonKeys.map((key) => byLesson.get(key));
  const cycleEarned =
    cycle1LessonKeys.length > 0 && cycleAggs.every((agg) => agg?.completed === true);
  out.push({
    id: QUIZ_CYCLE_1_BADGE_ID,
    lessonKey: null,
    earned: cycleEarned,
    earnedAt: cycleEarned
      ? cycleAggs.reduce<string | null>(
          (latest, agg) =>
            agg?.completedAt && (!latest || agg.completedAt > latest) ? agg.completedAt : latest,
          null,
        )
      : null,
    bestCorrect: cycleEarned
      ? cycleAggs.reduce((sum, agg) => sum + (agg?.bestCorrect ?? 0), 0)
      : null,
  });
  return out;
}
