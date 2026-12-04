export type TaskPriority = "p0" | "p1" | "p2" | "p3";

export interface PlannedTask {
  source: string;
  external_id: string;
  ref: string;
  title: string;
  priority: TaskPriority;
  score: number;
  token_p50: number;
  token_p80: number;
  due_at: number | null;
  reason_codes: string[];
}

export interface DeferredTask {
  task: PlannedTask;
  reason: string;
}

export interface PlanVersion {
  id: string;
  created_at: number;
  mode: "advisory";
  selected_tasks: PlannedTask[];
  deferred_tasks: DeferredTask[];
  explanation: string;
}
