import { scoreTask } from "./priority.js";
import type {
  DeferredTask,
  PlannedTask,
  PlanVersion,
  PolicySet,
  ResourceWindow,
  TaskProjection,
} from "./types.js";

const priorityRank = { p0: 0, p1: 1, p2: 2, p3: 3 } as const;

function isOpen(task: TaskProjection): boolean {
  return task.status === "todo" || task.status === "backlog";
}

function estimate(
  task: TaskProjection,
  policy: PolicySet,
): { tokenP50: number; tokenP80: number } {
  return {
    tokenP50: task.tokenP50 ?? policy.defaultTokenP50,
    tokenP80: task.tokenP80 ?? policy.defaultTokenP80,
  };
}

export function buildAdvisoryPlan(input: {
  tasks: TaskProjection[];
  windows: ResourceWindow[];
  policy: PolicySet;
  now: Date;
}): PlanVersion {
  const candidates = input.tasks
    .filter(isOpen)
    .map((task) => {
      const { score, reasonCodes } = scoreTask(task, input.now);
      const estimates = estimate(task, input.policy);
      const planned: PlannedTask = {
        source: task.source,
        externalId: task.externalId,
        ref: task.ref,
        title: task.title,
        priority: task.priority,
        score,
        tokenP50: estimates.tokenP50,
        tokenP80: estimates.tokenP80,
        reasonCodes,
        ...(task.dueAt ? { dueAt: task.dueAt } : {}),
      };
      return planned;
    })
    .sort((a, b) =>
      b.score - a.score
      || priorityRank[a.priority] - priorityRank[b.priority]
      || (a.dueAt?.getTime() ?? Number.POSITIVE_INFINITY)
        - (b.dueAt?.getTime() ?? Number.POSITIVE_INFINITY)
      || `${a.source}:${a.externalId}`.localeCompare(`${b.source}:${b.externalId}`)
    );

  const usableWindows = input.windows
    .filter((window) => window.endsAt.getTime() > input.now.getTime())
    .sort((a, b) => a.startsAt.getTime() - b.startsAt.getTime());

  const selectedTasks: PlannedTask[] = [];
  const deferredTasks: DeferredTask[] = [];
  let windowIndex = 0;
  let remainingTokens = usableWindows.length === 0
    ? 0
    : usableWindows[0]!.capacityTokens - (usableWindows[0]!.usedTokens ?? 0);

  for (const task of candidates) {
    while (windowIndex < usableWindows.length && remainingTokens <= 0) {
      windowIndex += 1;
      const window = usableWindows[windowIndex];
      remainingTokens = window
        ? window.capacityTokens - (window.usedTokens ?? 0)
        : 0;
    }

    if (windowIndex >= usableWindows.length) {
      deferredTasks.push({ ...task, reason: "no_resource_window" });
      continue;
    }

    const lowPriority = task.priority === "p2" || task.priority === "p3";
    if (lowPriority && remainingTokens - input.policy.protectedTokens < task.tokenP80) {
      deferredTasks.push({ ...task, reason: "protected_budget_guard" });
      continue;
    }

    if (remainingTokens < task.tokenP80) {
      deferredTasks.push({ ...task, reason: "not_enough_tokens_in_window" });
      continue;
    }

    remainingTokens -= task.tokenP80;
    selectedTasks.push(task);
  }

  return {
    id: `plan_${input.now.toISOString()}`,
    createdAt: input.now,
    mode: "advisory",
    selectedTasks,
    deferredTasks,
    explanation: selectedTasks.length === 0
      ? "Нет доступных задач или ресурсных окон."
      : "Задачи отсортированы по приоритету, сроку и доступному токенному бюджету; P2/P3 не расходуют защищённый резерв.",
  };
}
