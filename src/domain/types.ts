export type TaskPriority = "p0" | "p1" | "p2" | "p3";

export type TaskStatus =
  | "backlog"
  | "todo"
  | "in_progress"
  | "blocked"
  | "needs_input"
  | "in_review"
  | "done"
  | "cancelled";

export type SourceName = "doska" | "jira" | "linear" | "github_projects";

export interface TaskProjection {
  source: SourceName;
  externalId: string;
  /** Человекочитаемый ключ во внешней системе, например DSK-12 или SOVA-1. */
  ref: string;
  title: string;
  status: TaskStatus;
  priority: TaskPriority;
  dueAt?: Date;
  /** Ожидание, а не факт. */
  tokenP50?: number;
  tokenP80?: number;
  /** Строка или идентификатор человека/агента, которому адресована работа. */
  assigneeId?: string;
}

export interface ResourceWindow {
  id: string;
  provider: string;
  startsAt: Date;
  endsAt: Date;
  capacityTokens: number;
  usedTokens?: number;
}

export interface HumanWindow {
  id: string;
  actorId: string;
  startsAt: Date;
  endsAt: Date;
  kind: "focus" | "review" | "questions";
}

export interface PolicySet {
  maxActiveTasks: number;
  /** Буфер, доступный только P0/P1. */
  protectedTokens: number;
  defaultTokenP50: number;
  defaultTokenP80: number;
}

export interface PlannedTask {
  source: SourceName;
  externalId: string;
  ref: string;
  title: string;
  priority: TaskPriority;
  score: number;
  tokenP50: number;
  tokenP80: number;
  dueAt?: Date;
  reasonCodes: string[];
}

export interface DeferredTask extends PlannedTask {
  reason: string;
}

export interface PlanVersion {
  id: string;
  createdAt: Date;
  mode: "advisory";
  selectedTasks: PlannedTask[];
  deferredTasks: DeferredTask[];
  explanation: string;
}
