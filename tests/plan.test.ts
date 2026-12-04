import assert from "node:assert/strict";
import { test } from "node:test";
import { buildAdvisoryPlan } from "../src/domain/plan.js";
import type { ResourceWindow, TaskProjection } from "../src/domain/types.js";

const now = new Date("2026-12-04T12:00:00.000Z");

function task(input: Partial<TaskProjection>): TaskProjection {
  return {
    source: "doska",
    externalId: "1",
    ref: "DSK-1",
    title: "task",
    status: "todo",
    priority: "p2",
    tokenP50: 1_000,
    tokenP80: 2_000,
    ...input,
  };
}

function window(input: Partial<ResourceWindow> = {}): ResourceWindow {
  return {
    id: "w1",
    provider: "test",
    startsAt: new Date("2026-12-04T00:00:00.000Z"),
    endsAt: new Date("2026-12-05T00:00:00.000Z"),
    capacityTokens: 10_000,
    ...input,
  };
}

test("выбирает P0 раньше P1", () => {
  const plan = buildAdvisoryPlan({
    tasks: [
      task({ externalId: "1", ref: "DSK-1", priority: "p1" }),
      task({ externalId: "2", ref: "DSK-2", priority: "p0" }),
    ],
    windows: [window()],
    policy: {
      maxActiveTasks: 3,
      protectedTokens: 0,
      defaultTokenP50: 1_000,
      defaultTokenP80: 2_000,
    },
    now,
  });

  assert.equal(plan.selectedTasks[0]?.ref, "DSK-2");
  assert.equal(plan.selectedTasks[0]?.reasonCodes.includes("priority_p0"), true);
});

test("P2 не расходует защищённый резерв P0/P1", () => {
  const plan = buildAdvisoryPlan({
    tasks: [task({ priority: "p2", tokenP80: 3_000 })],
    windows: [window({ capacityTokens: 10_000 })],
    policy: {
      maxActiveTasks: 3,
      protectedTokens: 8_000,
      defaultTokenP50: 1_000,
      defaultTokenP80: 2_000,
    },
    now,
  });

  assert.equal(plan.selectedTasks.length, 0);
  assert.equal(plan.deferredTasks[0]?.reason, "protected_budget_guard");
});

test("закрытые задачи не попадают в план", () => {
  const plan = buildAdvisoryPlan({
    tasks: [task({ status: "done" }), task({ status: "cancelled" })],
    windows: [window()],
    policy: {
      maxActiveTasks: 3,
      protectedTokens: 0,
      defaultTokenP50: 1_000,
      defaultTokenP80: 2_000,
    },
    now,
  });

  assert.equal(plan.selectedTasks.length, 0);
  assert.equal(plan.deferredTasks.length, 0);
});
