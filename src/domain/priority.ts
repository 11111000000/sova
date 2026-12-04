import type { TaskPriority, TaskProjection } from "./types.js";

const priorityWeight: Record<TaskPriority, number> = {
  p0: 400,
  p1: 300,
  p2: 200,
  p3: 100,
};

export function scoreTask(
  task: TaskProjection,
  now: Date,
): { score: number; reasonCodes: string[] } {
  const reasonCodes: string[] = [];
  let score = priorityWeight[task.priority];

  if (!task.dueAt) {
    reasonCodes.push("no_deadline");
  } else if (task.dueAt.getTime() < now.getTime()) {
    score += 300;
    reasonCodes.push("overdue");
  } else {
    const hoursLeft = (task.dueAt.getTime() - now.getTime()) / 3_600_000;
    if (hoursLeft <= 24) {
      score += 200;
      reasonCodes.push("deadline_within_24h");
    } else if (hoursLeft <= 7 * 24) {
      score += 100;
      reasonCodes.push("deadline_within_week");
    }
  }

  if (task.priority === "p0") reasonCodes.push("priority_p0");
  if (task.priority === "p1") reasonCodes.push("priority_p1");

  return { score, reasonCodes };
}
