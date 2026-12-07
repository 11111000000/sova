type priority = P0 | P1 | P2 | P3

type status =
  | Backlog
  | Todo
  | In_progress
  | Blocked
  | Needs_input
  | In_review
  | Done
  | Cancelled

type source = Doska | Jira | Linear | Github_projects

type window_kind = Five_hour | Weekly | Manual

(* Происхождение оценки: External — источник дал число, Calibrated — выведено
   из фактов (Ф3), Default — подставила политика. Производная величина,
   а не хранимое поле: повторные записи не могут разойтись. *)
type estimate_provenance = External | Calibrated | Default

type task_projection = {
  source : source;
  external_id : string;
  ref : string;
  title : string;
  status : status;
  priority : priority;
  due_at : float option;
  token_p50 : float option;
  token_p80 : float option;
  (* Вторая валюта Ф1 (ADR 0006): часы агента. Обязательны с Ф7; пока
     необязательны — их отсутствие честно означает «данных нет», а не 0. *)
  agent_hours_p50 : float option;
  agent_hours_p80 : float option;
  assignee_id : string option;
}

(* Инвариант 4 ADR 0005: окно не владеет расходом. used_tokens выводится
   из usage facts при чтении; поле в записи окна отсутствует. *)
type resource_window = {
  id : string;
  provider : string;
  kind : window_kind;
  starts_at : float;
  ends_at : float;
  capacity_tokens : float;
}

type policy = {
  max_active_tasks : int;
  protected_tokens : float;
  default_token_p50 : float;
  default_token_p80 : float;
}

type usage_event = {
  id : string;
  provider : string;
  source : string;
  external_id : string;
  window_id : string option;
  started_at : float;
  ended_at : float;
  input_tokens : float;
  output_tokens : float;
  result : string;
}

type ledger = {
  version : int;
  windows : resource_window list;
  usage_events : usage_event list;
  policy : policy;
}

type planned_task = {
  source : source;
  external_id : string;
  ref : string;
  title : string;
  priority : priority;
  score : float;
  token_p50 : float;
  token_p80 : float;
  agent_hours_p80 : float option;
  due_at : float option;
  reason_codes : string list;
}

type deferred_task = { planned : planned_task; reason : string }

(* Σ p80 ≠ p80 суммы: единственная честная операция над квантилями в Ф1 —
   консервативная верхняя граница. Вероятностная свёртка — Ф3, после данных. *)
type plan_bound_kind = Conservative_upper_bound

type plan_version = {
  id : string;
  created_at : float;
  selected_tasks : planned_task list;
  deferred_tasks : deferred_task list;
  explanation : string;
  tokens_bound : float;
  agent_hours_bound : float option;
  bound_kind : plan_bound_kind;
  (* Спрос P0/P1, который резерв обязан покрывать: политика остаётся
     человеческой, но планировщик видит спрос, а не слепую константу. *)
  protected_demand_p80 : float;
  degraded : string list;
}

let source_to_string = function
  | Doska -> "doska"
  | Jira -> "jira"
  | Linear -> "linear"
  | Github_projects -> "github_projects"

let priority_to_string = function
  | P0 -> "p0"
  | P1 -> "p1"
  | P2 -> "p2"
  | P3 -> "p3"

let status_to_string = function
  | Backlog -> "backlog"
  | Todo -> "todo"
  | In_progress -> "in_progress"
  | Blocked -> "blocked"
  | Needs_input -> "needs_input"
  | In_review -> "in_review"
  | Done -> "done"
  | Cancelled -> "cancelled"

let window_kind_to_string = function
  | Five_hour -> "five_hour"
  | Weekly -> "weekly"
  | Manual -> "manual"

let plan_bound_kind_to_string = function
  | Conservative_upper_bound -> "conservative_upper_bound"

let estimate_provenance_to_string = function
  | External -> "external"
  | Calibrated -> "calibrated"
  | Default -> "default"
