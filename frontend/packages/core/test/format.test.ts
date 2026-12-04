import test from "node:test";
import assert from "node:assert/strict";
import { formatEpochSeconds, formatReasons, reasonLabel } from "../src/logic/format.js";

test("reason code становится понятным текстом", () => {
  assert.equal(reasonLabel("protected_budget_guard"), "защищён резерв P0/P1");
  assert.equal(reasonLabel("custom_code"), "custom_code");
});

test("причины объединяются в одну строку", () => {
  assert.equal(formatReasons(["priority_p0", "overdue"]), "приоритет P0 · просрочено");
});

test("время показывается или тире", () => {
  assert.notEqual(formatEpochSeconds(1764859200), "—");
  assert.equal(formatEpochSeconds(null), "—");
});
