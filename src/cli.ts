import { buildAdvisoryPlan } from "./domain/plan.js";
import type { PolicySet } from "./domain/types.js";
import { createDoskaTaskSource } from "./adapters/doska.js";

const defaultPolicy: PolicySet = {
  maxActiveTasks: 3,
  protectedTokens: 20_000,
  defaultTokenP50: 5_000,
  defaultTokenP80: 12_000,
};

async function planCommand(): Promise<void> {
  const baseUrl = process.env.DOSKA_URL ?? process.env.DOSKA_BASE_URL;
  const token = process.env.DOSKA_TOKEN;
  if (!baseUrl || !token) {
    console.error("Нужны DOSKA_URL (или DOSKA_BASE_URL) и DOSKA_TOKEN.");
    process.exitCode = 2;
    return;
  }

  const source = createDoskaTaskSource({ baseUrl, token });
  const tasks = await source.listTasks();
  const plan = buildAdvisoryPlan({
    tasks,
    windows: [],
    policy: defaultPolicy,
    now: new Date(),
  });

  console.log(JSON.stringify(plan, null, 2));
}

const command = process.argv[2] ?? "help";
if (command === "plan") {
  await planCommand();
} else {
  console.log("Sova Planner v0.1.0");
  console.log("Команды:");
  console.log("  plan  advisory-план по открытым задачам Doska");
}
