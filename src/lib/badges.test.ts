import assert from "node:assert/strict";
import { test } from "node:test";
import { BADGE_COPY, BADGE_IDS, quizBadgeGrid, quizBadgesEarned, type QuizCycleSpec } from "./badges.ts";

const CYCLE_1 = ["L1", "L2", "L3", "L4", "L5"];
const CYCLE_2 = [
  "L6", "L7", "L8", "L9", "L10", "L11", "L12", "L13", "L14", "L15", "L16", "L17", "L18", "L19", "L20",
  "L21", "L22",
];
const CYCLES_1: QuizCycleSpec[] = [{ badgeId: "quiz_cycle_1", lessonKeys: CYCLE_1 }];
const CYCLES_1_2: QuizCycleSpec[] = [
  { badgeId: "quiz_cycle_1", lessonKeys: CYCLE_1 },
  { badgeId: "quiz_cycle_2", lessonKeys: CYCLE_2 },
];

test("badge copy: every badge id has a name and hint in pt, en and es", () => {
  for (const id of BADGE_IDS) {
    const copy = BADGE_COPY[id];
    assert.ok(copy, `missing copy for ${id}`);
    for (const locale of ["pt", "en", "es"] as const) {
      assert.ok(copy.names[locale].trim().length > 0, `${id} name ${locale}`);
      assert.ok(copy.hints[locale].trim().length > 0, `${id} hint ${locale}`);
    }
  }
});

test("quiz badges: one badge per completed Ciclo 1 lesson quiz", () => {
  assert.deepEqual(quizBadgesEarned([], CYCLES_1), []);
  assert.deepEqual(quizBadgesEarned(["L1"], CYCLES_1), ["quiz_l1"]);
  assert.deepEqual(quizBadgesEarned(["L3", "L1"], CYCLES_1), ["quiz_l1", "quiz_l3"]);
});

test("quiz badges: the cycle badge needs every Ciclo 1 lesson completed", () => {
  assert.deepEqual(quizBadgesEarned(["L1", "L2", "L3", "L4"], CYCLES_1), [
    "quiz_l1",
    "quiz_l2",
    "quiz_l3",
    "quiz_l4",
  ]);
  assert.deepEqual(quizBadgesEarned(CYCLE_1, CYCLES_1), [
    "quiz_l1",
    "quiz_l2",
    "quiz_l3",
    "quiz_l4",
    "quiz_l5",
    "quiz_cycle_1",
  ]);
});

test("quiz badges: unknown lessons and an unknown cycle earn nothing", () => {
  assert.deepEqual(quizBadgesEarned(["L99", "L150"], CYCLES_1), []);
  assert.deepEqual(quizBadgesEarned(CYCLE_1, []), ["quiz_l1", "quiz_l2", "quiz_l3", "quiz_l4", "quiz_l5"]);
});

test("quiz badges: Ciclo 2 lessons earn their badges and the Ciclo 2 cycle badge", () => {
  assert.deepEqual(quizBadgesEarned(["L6"], CYCLES_1_2), ["quiz_l6"]);
  assert.deepEqual(quizBadgesEarned(CYCLE_2.slice(0, 16), CYCLES_1_2), [
    "quiz_l6",
    "quiz_l7",
    "quiz_l8",
    "quiz_l9",
    "quiz_l10",
    "quiz_l11",
    "quiz_l12",
    "quiz_l13",
    "quiz_l14",
    "quiz_l15",
    "quiz_l16",
    "quiz_l17",
    "quiz_l18",
    "quiz_l19",
    "quiz_l20",
    "quiz_l21",
  ]);
  const all = quizBadgesEarned(CYCLE_2, CYCLES_1_2);
  assert.equal(all.length, 18);
  assert.equal(all[all.length - 1], "quiz_cycle_2");
  // Ciclo 2 completion alone never awards the Ciclo 1 badge.
  assert.ok(!all.includes("quiz_cycle_1"));
});

test("quiz badge grid: no progress still lists every badge, all unearned", () => {
  const grid = quizBadgeGrid([], CYCLES_1);
  assert.deepEqual(
    grid.map((e) => e.id),
    ["quiz_l1", "quiz_l2", "quiz_l3", "quiz_l4", "quiz_l5", "quiz_cycle_1"],
  );
  for (const entry of grid) {
    assert.equal(entry.earned, false);
    assert.equal(entry.earnedAt, null);
    assert.equal(entry.bestCorrect, null);
  }
  assert.deepEqual(
    grid.map((e) => e.lessonKey),
    ["L1", "L2", "L3", "L4", "L5", null],
  );
});

test("quiz badge grid: Ciclo 2 follows Ciclo 1, cycle badge after its lessons", () => {
  const grid = quizBadgeGrid([], CYCLES_1_2);
  assert.deepEqual(
    grid.map((e) => e.id),
    [
      "quiz_l1", "quiz_l2", "quiz_l3", "quiz_l4", "quiz_l5", "quiz_cycle_1",
      "quiz_l6", "quiz_l7", "quiz_l8", "quiz_l9", "quiz_l10", "quiz_l11", "quiz_l12",
      "quiz_l13", "quiz_l14", "quiz_l15", "quiz_l16", "quiz_l17", "quiz_l18", "quiz_l19",
      "quiz_l20", "quiz_l21", "quiz_l22", "quiz_cycle_2",
    ],
  );
  assert.equal(grid.length, 24);
});

test("quiz badge grid: a completed lesson carries its date and best score", () => {
  const grid = quizBadgeGrid(
    [{ lessonKey: "L2", completed: true, completedAt: "2026-12-30T10:00:00.000Z", bestCorrect: 10 }],
    CYCLES_1,
  );
  const l2 = grid.find((e) => e.id === "quiz_l2")!;
  assert.equal(l2.earned, true);
  assert.equal(l2.earnedAt, "2026-12-30T10:00:00.000Z");
  assert.equal(l2.bestCorrect, 10);
  assert.equal(grid.find((e) => e.id === "quiz_cycle_1")!.earned, false);
});

test("quiz badge grid: locale rows aggregate — best score wins, earliest completion dates", () => {
  const grid = quizBadgeGrid(
    [
      { lessonKey: "L1", completed: true, completedAt: "2026-12-30T10:00:00.000Z", bestCorrect: 9 },
      { lessonKey: "L1", completed: true, completedAt: "2026-12-28T09:00:00.000Z", bestCorrect: 11 },
      { lessonKey: "L1", completed: false, completedAt: null, bestCorrect: 7 },
    ],
    CYCLES_1,
  );
  const l1 = grid.find((e) => e.id === "quiz_l1")!;
  assert.equal(l1.earned, true);
  assert.equal(l1.earnedAt, "2026-12-28T09:00:00.000Z");
  assert.equal(l1.bestCorrect, 11);
});

test("quiz badge grid: cycle badge dates from the last lesson and sums the bests", () => {
  const facts = CYCLE_1.map((lessonKey, i) => ({
    lessonKey,
    completed: true,
    completedAt: `2026-12-${20 + i}T10:00:00.000Z`,
    bestCorrect: 8 + i,
  }));
  const grid = quizBadgeGrid(facts, CYCLES_1);
  const cycle = grid.find((e) => e.id === "quiz_cycle_1")!;
  assert.equal(cycle.earned, true);
  assert.equal(cycle.earnedAt, "2026-12-24T10:00:00.000Z");
  assert.equal(cycle.bestCorrect, 8 + 9 + 10 + 11 + 12);
  // Grid and the earned-only derivation agree on which badges are earned.
  assert.deepEqual(
    grid.filter((e) => e.earned).map((e) => e.id),
    quizBadgesEarned(CYCLE_1, CYCLES_1),
  );
});

test("quiz badge grid: Ciclo 2 badge earns only when all 17 lessons are done", () => {
  const facts = CYCLE_2.map((lessonKey, i) => ({
    lessonKey,
    completed: true,
    completedAt: `2027-01-${String(1 + i).padStart(2, "0")}T10:00:00.000Z`,
    bestCorrect: 9,
  }));
  const grid = quizBadgeGrid(facts, CYCLES_1_2);
  const cycle2 = grid.find((e) => e.id === "quiz_cycle_2")!;
  assert.equal(cycle2.earned, true);
  assert.equal(cycle2.earnedAt, "2027-01-17T10:00:00.000Z");
  assert.equal(cycle2.bestCorrect, 9 * 17);
  assert.equal(grid.find((e) => e.id === "quiz_cycle_1")!.earned, false);
});
