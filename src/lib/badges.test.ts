import assert from "node:assert/strict";
import { test } from "node:test";
import { BADGE_COPY, BADGE_IDS, quizBadgesEarned } from "./badges.ts";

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
