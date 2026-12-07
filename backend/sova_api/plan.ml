open Sova_domain.Types

let ( let* ) result f = Result.bind result f

let source = function
  | `String "doska" -> Ok Doska
  | `String "jira" -> Ok Jira
  | `String "linear" -> Ok Linear
  | `String "github_projects" -> Ok Github_projects
  | _ -> Error "source: ожидалось doska | jira | linear | github_projects"

let status = function
  | `String "backlog" -> Ok Backlog
  | `String "todo" -> Ok Todo
  | `String "in_progress" -> Ok In_progress
  | `String "blocked" -> Ok Blocked
  | `String "needs_input" -> Ok Needs_input
  | `String "in_review" -> Ok In_review
  | `String "done" -> Ok Done
  | `String "cancelled" -> Ok Cancelled
  | _ -> Error "status: неизвестный статус задачи"

let priority = function
  | `String "p0" -> Ok P0
  | `String "p1" -> Ok P1
  | `String "p2" -> Ok P2
  | `String "p3" -> Ok P3
  | _ -> Error "priority: ожидалось p0 | p1 | p2 | p3"

let parse_enum parser json path =
  match Yojson.Safe.Util.member path json with
  | `String value -> parser (`String value)
  | _ -> Error (path ^ ": ожидалась строка перечисления")

let task json =
  let open Result in
  let* source_value = Json.string_field json "source" in
  let* source = source (`String source_value) in
  let* external_id = Json.string_field json "external_id" in
  let* ref = Json.string_field json "ref" in
  let* title = Json.string_field json "title" in
  let* status = parse_enum status json "status" in
  let* priority = parse_enum priority json "priority" in
  let* due_at = Json.optional_float_field json "due_at" in
  let* token_p50 = Json.optional_float_field json "token_p50" in
  let* token_p80 = Json.optional_float_field json "token_p80" in
  let* agent_hours_p50 = Json.optional_float_field json "agent_hours_p50" in
  let* agent_hours_p80 = Json.optional_float_field json "agent_hours_p80" in
  let* assignee_id = Json.optional_string_field json "assignee_id" in
  Ok
    {
      source;
      external_id;
      ref;
      title;
      status;
      priority;
      due_at;
      token_p50;
      token_p80;
      agent_hours_p50;
      agent_hours_p80;
      assignee_id;
    }

let tasks json =
  let open Result in
  let* items = Json.array_field json "tasks" ~default:[] in
  List.fold_left
    (fun outcome item ->
      match (outcome, task item) with
      | Ok tasks, Ok task -> Ok (task :: tasks)
      | Error error, _ -> Error error
      | _, Error error -> Error error)
    (Ok []) items
  |> Result.map List.rev

let window json =
  let open Result in
  let* kind_value = Json.string_field json "kind" in
  let* kind =
    match kind_value with
    | "five_hour" -> Ok Five_hour
    | "weekly" -> Ok Weekly
    | "manual" -> Ok Manual
    | _ -> Error "kind: ожидалось five_hour | weekly | manual"
  in
  let* id = Json.string_field json "id" in
  let* provider = Json.string_field json "provider" in
  let* starts_at = Json.float_field json "starts_at" in
  let* ends_at = Json.float_field json "ends_at" in
  let* capacity_tokens = Json.float_field json "capacity_tokens" in
  Ok { id; provider; kind; starts_at; ends_at; capacity_tokens }

let windows json =
  let open Result in
  let* items = Json.array_field json "windows" ~default:[] in
  List.fold_left
    (fun outcome item ->
      match (outcome, window item) with
      | Ok windows, Ok window -> Ok (window :: windows)
      | Error error, _ -> Error error
      | _, Error error -> Error error)
    (Ok []) items
  |> Result.map List.rev

(* Факты расхода нужны планировщику: остаток окна — вывод, а не поле. *)
let usage_events json =
  let open Result in
  let* items = Json.array_field json "usage_events" ~default:[] in
  List.fold_left
    (fun outcome item ->
      match (outcome, Sova_ledger.Json.parse_usage item) with
      | Ok events, Ok event -> Ok (event :: events)
      | Error error, _ -> Error error
      | _, Error error -> Error error)
    (Ok []) items
  |> Result.map List.rev

let default_policy =
  {
    max_active_tasks = 3;
    protected_tokens = 20000.0;
    default_token_p50 = 5000.0;
    default_token_p80 = 12000.0;
  }

let policy json =
  let json = match Yojson.Safe.Util.member "policy" json with `Assoc _ -> Yojson.Safe.Util.member "policy" json | _ -> `Assoc [] in
  let read name default parse =
    match Yojson.Safe.Util.member name json with
    | `Null -> Ok default
    | value -> parse value
  in
  let open Result in
  let* max_active_tasks =
    read "max_active_tasks" default_policy.max_active_tasks (fun value ->
        match value with
        | `Int value when value > 0 -> Ok value
        | _ -> Error "policy.max_active_tasks: ожидалось положительное целое")
  in
  let* protected_tokens =
    read "protected_tokens" default_policy.protected_tokens (fun value ->
        match value with
        | `Float value -> Ok value
        | `Int value -> Ok (float_of_int value)
        | _ -> Error "policy.protected_tokens: ожидалось число")
  in
  let* default_token_p50 =
    read "default_token_p50" default_policy.default_token_p50 (fun value ->
        match value with
        | `Float value -> Ok value
        | `Int value -> Ok (float_of_int value)
        | _ -> Error "policy.default_token_p50: ожидалось число")
  in
  let* default_token_p80 =
    read "default_token_p80" default_policy.default_token_p80 (fun value ->
        match value with
        | `Float value -> Ok value
        | `Int value -> Ok (float_of_int value)
        | _ -> Error "policy.default_token_p80: ожидалось число")
  in
  Ok { max_active_tasks; protected_tokens; default_token_p50; default_token_p80 }

let optional_float_json = function
  | Some value -> `Float value
  | None -> `Null

let planned_task_to_json task =
  `Assoc
    [
      ("source", `String (String.lowercase_ascii (Sova_domain.Types.source_to_string task.source)));
      ("external_id", `String task.external_id);
      ("ref", `String task.ref);
      ("title", `String task.title);
      ("priority", `String (String.lowercase_ascii (Sova_domain.Types.priority_to_string task.priority)));
      ("score", `Float task.score);
      ("token_p50", `Float task.token_p50);
      ("token_p80", `Float task.token_p80);
      ("agent_hours_p80", optional_float_json task.agent_hours_p80);
      ("due_at", optional_float_json task.due_at);
      ("reason_codes", `List (List.map (fun reason -> `String reason) task.reason_codes));
    ]

let deferred_task_to_json deferred =
  `Assoc [ ("task", planned_task_to_json deferred.planned); ("reason", `String deferred.reason) ]

let task_projection_to_json (task : Sova_domain.Types.task_projection) =
  let optional_string = function
    | Some value -> `String value
    | None -> `Null
  in
  `Assoc
    [
      ("source", `String (Sova_domain.Types.source_to_string task.source));
      ("external_id", `String task.external_id);
      ("ref", `String task.ref);
      ("title", `String task.title);
      ("priority", `String (Sova_domain.Types.priority_to_string task.priority));
      ("status", `String (Sova_domain.Types.status_to_string task.status));
      ("due_at", optional_float_json task.due_at);
      ("token_p50", optional_float_json task.token_p50);
      ("token_p80", optional_float_json task.token_p80);
      ("agent_hours_p50", optional_float_json task.agent_hours_p50);
      ("agent_hours_p80", optional_float_json task.agent_hours_p80);
      ("assignee_id", optional_string task.assignee_id);
    ]

let plan_to_json plan =
  `Assoc
    [
      ("id", `String plan.id);
      ("created_at", `Float plan.created_at);
      ("mode", `String "advisory");
      ( "selected_tasks",
        `List (List.map planned_task_to_json plan.selected_tasks) );
      ( "deferred_tasks",
        `List (List.map deferred_task_to_json plan.deferred_tasks) );
      ("explanation", `String plan.explanation);
      (* Честная бюджетная граница: Σ p80, а не p80 суммы. Две валюты —
         токены и часы агента — не смешиваются никогда. *)
      ("tokens_bound", `Float plan.tokens_bound);
      ("agent_hours_bound", optional_float_json plan.agent_hours_bound);
      ("bound_kind", `String (Sova_domain.Types.plan_bound_kind_to_string plan.bound_kind));
      ("protected_demand_p80", `Float plan.protected_demand_p80);
      ("degraded", `List (List.map (fun flag -> `String flag) plan.degraded));
    ]

let parse_now json =
  match Yojson.Safe.Util.member "now" json with
  | `Float value -> Ok value
  | `Int value -> Ok (float_of_int value)
  | `Null -> Ok (Unix.gettimeofday ())
  | _ -> Error "now: ожидалось время в секундах Unix"

let build json =
  let open Result in
  let* now = parse_now json in
  let* tasks = tasks json in
  let* windows = windows json in
  let* usage_events = usage_events json in
  let* policy = policy json in
  Ok (Sova_domain.Plan.build_advisory_plan ~tasks ~windows ~usage_events ~policy ~now ~degraded:[])
