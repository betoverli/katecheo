import assert from "node:assert/strict";
import { test } from "node:test";
import { BADGE_COPY, BADGE_IDS, quizBadgeGrid, quizBadgesEarned } from "./badges.ts";

const CYCLE_1 = ["L1", "L2", "L3", "L4", "L5"];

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
  assert.deepEqual(quizBadgesEarned([], CYCLE_1), []);
  assert.deepEqual(quizBadgesEarned(["L1"], CYCLE_1), ["quiz_l1"]);
  assert.deepEqual(quizBadgesEarned(["L3", "L1"], CYCLE_1), ["quiz_l1", "quiz_l3"]);
});

test("quiz badges: the cycle badge needs every Ciclo 1 lesson completed", () => {
  assert.deepEqual(quizBadgesEarned(["L1", "L2", "L3", "L4"], CYCLE_1), [
    "quiz_l1",
    "quiz_l2",
    "quiz_l3",
    "quiz_l4",
  ]);
  assert.deepEqual(quizBadgesEarned(CYCLE_1, CYCLE_1), [
    "quiz_l1",
    "quiz_l2",
    "quiz_l3",
    "quiz_l4",
    "quiz_l5",
    "quiz_cycle_1",
  ]);
});

test("quiz badges: unknown lessons and an unknown cycle earn nothing", () => {
  assert.deepEqual(quizBadgesEarned(["L99", "L150"], CYCLE_1), []);
  assert.deepEqual(quizBadgesEarned(CYCLE_1, []), ["quiz_l1", "quiz_l2", "quiz_l3", "quiz_l4", "quiz_l5"]);
});

test("quiz badge grid: no progress still lists every badge, all unearned", () => {
  const grid = quizBadgeGrid([], CYCLE_1);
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

test("quiz badge grid: a completed lesson carries its date and best score", () => {
  const grid = quizBadgeGrid(
    [{ lessonKey: "L2", completed: true, completedAt: "2026-12-30T10:00:00.000Z", bestCorrect: 10 }],
    CYCLE_1,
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
    CYCLE_1,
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
  const grid = quizBadgeGrid(facts, CYCLE_1);
  const cycle = grid.find((e) => e.id === "quiz_cycle_1")!;
  assert.equal(cycle.earned, true);
  assert.equal(cycle.earnedAt, "2026-12-24T10:00:00.000Z");
  assert.equal(cycle.bestCorrect, 8 + 9 + 10 + 11 + 12);
  // Grid and the earned-only derivation agree on which badges are earned.
  assert.deepEqual(
    grid.filter((e) => e.earned).map((e) => e.id),
    quizBadgesEarned(CYCLE_1, CYCLE_1),
  );
});
