import test from "node:test";
import assert from "node:assert/strict";
import {
  formatEpochSeconds,
  formatExhaustsAt,
  formatHours,
  formatReasons,
  formatTokens,
  reasonLabel,
} from "../src/logic/format.js";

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

test("токены форматируются по локали", () => {
  assert.equal(formatTokens(99600), "99\u00A0600");
  assert.equal(formatTokens(0), "0");
});

test("часы читаются без выдуманной точности", () => {
  assert.equal(formatHours(24), "24 ч");
  assert.equal(formatHours(1.5), "1,5 ч");
  assert.equal(formatHours(0.4), "24 мин");
  assert.equal(formatHours(-1), "—");
});

test("прогноз исчерпания не выдумывает данные", () => {
  assert.equal(formatExhaustsAt(null), "данных нет");
  assert.equal(formatExhaustsAt(Date.now() / 1000 - 100), "исчерпано");
  const soon = Date.now() / 1000 + 3600;
  assert.equal(formatExhaustsAt(soon), "через 1 ч");
});
