import type { SourceName, TaskProjection } from "../domain/types.js";

interface DoskaTaskJson {
  ref?: string;
  title?: string;
  status?: string;
  priority?: string;
  due_at?: string;
  id?: string;
  assignee_id?: string;
}

export interface DoskaConfig {
  baseUrl: string;
  token: string;
  limit?: number;
  fetchImpl?: typeof fetch;
}

const acceptedStatuses = new Set([
  "backlog",
  "todo",
  "in_progress",
  "blocked",
  "needs_input",
  "in_review",
  "done",
  "cancelled",
]);

const acceptedPriorities = new Set(["p0", "p1", "p2", "p3"]);

export function createDoskaTaskSource(config: DoskaConfig) {
  const doFetch = config.fetchImpl ?? fetch;

  return {
    source: "doska" as SourceName,
    async listTasks(): Promise<TaskProjection[]> {
      const limit = config.limit ?? 100;
      const target = new URL(`/api/v1/tasks/mine?limit=${limit}`, config.baseUrl);
      const response = await doFetch(target, {
        headers: { authorization: `Bearer ${config.token}` },
      });
      if (!response.ok) {
        throw new Error(`Doska API ${response.status}: ${await response.text()}`);
      }

      const payload = (await response.json()) as { items?: DoskaTaskJson[] };
      return (payload.items ?? []).flatMap((item): TaskProjection[] => {
        if (!item.id || !item.title) return [];
        const status = acceptedStatuses.has(item.status ?? "")
          ? item.status as TaskProjection["status"]
          : "backlog";
        const priority = acceptedPriorities.has(item.priority ?? "")
          ? item.priority as TaskProjection["priority"]
          : "p2";
        return [{
          source: "doska",
          externalId: item.id,
          ref: item.ref ?? item.id,
          title: item.title,
          status,
          priority,
          ...(item.due_at ? { dueAt: new Date(item.due_at) } : {}),
          ...(item.assignee_id ? { assigneeId: item.assignee_id } : {}),
        }];
      });
    },
  };
}
