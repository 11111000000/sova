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

export type WindowKind = "five_hour" | "weekly" | "manual";

export interface ResourceWindow {
  id: string;
  provider: string;
  kind: WindowKind;
  starts_at: number;
  ends_at: number;
  capacity_tokens: number;
  used_tokens?: number;
  remaining_tokens?: number;
}

export interface ResourcePolicy {
  max_active_tasks: number;
  protected_tokens: number;
  default_token_p50: number;
  default_token_p80: number;
}

export interface ResourceLedger {
  version: 1;
  windows: ResourceWindow[];
  usage_events: unknown[];
  policy: ResourcePolicy;
}
