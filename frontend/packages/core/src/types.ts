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
  agent_hours_p80: number | null;
  due_at: number | null;
  reason_codes: string[];
}

export interface DeferredTask {
  task: PlannedTask;
  reason: string;
}

export type PlanBoundKind = "conservative_upper_bound";

export interface PlanVersion {
  id: string;
  created_at: number;
  mode: "advisory";
  selected_tasks: PlannedTask[];
  deferred_tasks: DeferredTask[];
  explanation: string;
  tokens_bound: number;
  agent_hours_bound: number | null;
  bound_kind: PlanBoundKind;
  protected_demand_p80: number;
  degraded: string[];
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
  version: number;
  windows: ResourceWindow[];
  usage_events: unknown[];
  policy: ResourcePolicy;
}

export type TaskStatus =
  | "backlog"
  | "todo"
  | "in_progress"
  | "blocked"
  | "needs_input"
  | "in_review"
  | "done"
  | "cancelled";

export interface DoskaTask {
  source: string;
  external_id: string;
  ref: string;
  title: string;
  status: TaskStatus;
  priority: TaskPriority;
  due_at: number | null;
  token_p50: number | null;
  token_p80: number | null;
  agent_hours_p50: number | null;
  agent_hours_p80: number | null;
  assignee_id: string | null;
}

export interface DoskaTasksResponse {
  source: string;
  count: number;
  truncated: boolean;
  counts: Partial<Record<TaskStatus, number>>;
  items: DoskaTask[];
}

export interface DiagnosticsDoska {
  configured: boolean;
  base_url: string;
  reachable: boolean;
  detail: string;
}

export interface DiagnosticsLedger {
  path: string;
  exists: boolean;
  windows: number;
  usage_events: number;
  error: string | null;
}

export interface SystemDiagnostics {
  service: string;
  version: string;
  mode: string;
  uptime_seconds: number;
  now: number;
  doska: DiagnosticsDoska;
  ledger: DiagnosticsLedger;
}

export interface UsageWindowReport {
  window_id: string;
  provider: string;
  kind: WindowKind;
  starts_at: number;
  ends_at: number;
  capacity_tokens: number;
  used_tokens: number;
  remaining_tokens: number;
  usage_events: number;
  burn_tokens_per_hour: number | null;
  exhausts_at: number | null;
}

export interface UsageEventView {
  id: string;
  provider: string;
  source: string;
  external_id: string;
  window_id: string | null;
  started_at: number;
  ended_at: number;
  input_tokens: number;
  output_tokens: number;
  total_tokens: number;
  result: string;
}

export interface UsageReport {
  generated_at: number;
  windows: UsageWindowReport[];
  recent_events: UsageEventView[];
}

export interface PlanAcceptance {
  type: "acceptance";
  plan_id: string;
  accepted_at: number;
}

export interface PlanAcceptancesList {
  count: number;
  total: number;
  truncated: boolean;
  skipped: number;
  items: PlanAcceptance[];
}

export interface SovaConfig {
  doska_origin: string;
}

export interface PlanHistoryList {
  count: number;
  total: number;
  truncated: boolean;
  skipped: number;
  items: PlanVersion[];
}
