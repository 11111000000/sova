open Sova_domain.Types

let ( let* ) result f = Result.bind result f

let optional_float = function
  | Some value -> `Float value
  | None -> `Null

let optional_string = function
  | Some value -> `String value
  | None -> `Null

let member name json = Yojson.Safe.Util.member name json

let string_field json name =
  match member name json with
  | `String value -> Ok value
  | _ -> Error (name ^ ": ожидалась строка")

let optional_string_field json name =
  match member name json with
  | `Null -> Ok None
  | `String value -> Ok (Some value)
  | _ -> Error (name ^ ": ожидалась строка или null")

let float_field json name =
  match member name json with
  | `Float value -> Ok value
  | `Int value -> Ok (float_of_int value)
  | _ -> Error (name ^ ": ожидалось число")

let optional_float_field json name =
  match member name json with
  | `Null -> Ok None
  | `Float value -> Ok (Some value)
  | `Int value -> Ok (Some (float_of_int value))
  | _ -> Error (name ^ ": ожидалось число или null")

let int_field json name =
  match member name json with
  | `Int value -> Ok value
  | _ -> Error (name ^ ": ожидалось целое число")

let array_field json name =
  match member name json with
  | `List items -> Ok items
  | `Null -> Ok []
  | _ -> Error (name ^ ": ожидался массив")

let window_kind = function
  | `String "five_hour" -> Ok Five_hour
  | `String "weekly" -> Ok Weekly
  | `String "manual" -> Ok Manual
  | _ -> Error "kind: ожидалось five_hour | weekly | manual"

let parse_window json =
  let open Result in
  let* id = string_field json "id" in
  let* provider = string_field json "provider" in
  let* kind_value = string_field json "kind" in
  let* kind = window_kind (`String kind_value) in
  let* starts_at = float_field json "starts_at" in
  let* ends_at = float_field json "ends_at" in
  let* capacity_tokens = float_field json "capacity_tokens" in
  (* v1 хранил used_tokens в окнах; v2 выводит его из usage_events,
     поэтому старое поле молча игнорируется при чтении. *)
  Ok { id; provider; kind; starts_at; ends_at; capacity_tokens }

let parse_usage json =
  let open Result in
  let* id = string_field json "id" in
  let* provider = string_field json "provider" in
  let* source = string_field json "source" in
  let* external_id = string_field json "external_id" in
  let* window_id = optional_string_field json "window_id" in
  let* started_at = float_field json "started_at" in
  let* ended_at = float_field json "ended_at" in
  let* input_tokens = float_field json "input_tokens" in
  let* output_tokens = float_field json "output_tokens" in
  let* result = string_field json "result" in
  Ok { id; provider; source; external_id; window_id; started_at; ended_at; input_tokens; output_tokens; result }

let parse_policy json =
  let open Result in
  let* max_active_tasks = int_field json "max_active_tasks" in
  let* protected_tokens = float_field json "protected_tokens" in
  let* default_token_p50 = float_field json "default_token_p50" in
  let* default_token_p80 = float_field json "default_token_p80" in
  Ok { max_active_tasks; protected_tokens; default_token_p50; default_token_p80 }

let fold_results parser items =
  List.fold_left
    (fun outcome item ->
      match (outcome, parser item) with
      | Ok values, Ok value -> Ok (value :: values)
      | Error error, _ -> Error error
      | _, Error error -> Error error)
    (Ok []) items
  |> Result.map List.rev

let parse_ledger json =
  let open Result in
  let* version =
    match member "version" json with
    | `Int value when value = 1 || value = 2 -> Ok value
    | `Null -> Ok 1
    | `Int value ->
        Error (Printf.sprintf "version: ledger v%d новее Sova — обнови Sova" value)
    | _ -> Error "version: ожидалось число"
  in
  let* window_items = array_field json "windows" in
  let* windows = fold_results parse_window window_items in
  let* usage_items = array_field json "usage_events" in
  let* usage_events = fold_results parse_usage usage_items in
  let policy =
    match member "policy" json with
    | `Assoc _ -> parse_policy (member "policy" json)
    | `Null -> Ok Ledger.default_policy
    | _ -> Error "policy: ожидался объект"
  in
  let* policy = policy in
  Ok { version; windows; usage_events; policy }

let policy_to_json (policy : policy) : Yojson.Safe.t =
  `Assoc
    [
      ("max_active_tasks", `Int policy.max_active_tasks);
      ("protected_tokens", `Float policy.protected_tokens);
      ("default_token_p50", `Float policy.default_token_p50);
      ("default_token_p80", `Float policy.default_token_p80);
    ]

(* Форма хранения v2: окно не владеет расходом — used/remaining не пишутся. *)
let window_to_json (window : resource_window) : Yojson.Safe.t =
  `Assoc
    [
      ("id", `String window.id);
      ("provider", `String window.provider);
      ("kind", `String (Sova_domain.Types.window_kind_to_string window.kind));
      ("starts_at", `Float window.starts_at);
      ("ends_at", `Float window.ends_at);
      ("capacity_tokens", `Float window.capacity_tokens);
    ]

(* API-вид: расход выводится из фактов на лету — UI видит used/remaining. *)
let window_view_to_json ~(events : usage_event list) (window : resource_window) :
  Yojson.Safe.t =
  let used = Sova_domain.Plan.window_used_tokens window events in
  window_to_json window
  |> fun (assoc : Yojson.Safe.t) ->
  (match assoc with
  | `Assoc fields -> `Assoc (fields @ [
      ("used_tokens", `Float used);
      ("remaining_tokens", `Float (window.capacity_tokens -. used));
    ])
  | other -> other)

let usage_to_json (usage : usage_event) : Yojson.Safe.t =
  `Assoc
    [
      ("id", `String usage.id);
      ("provider", `String usage.provider);
      ("source", `String usage.source);
      ("external_id", `String usage.external_id);
      ("window_id", optional_string usage.window_id);
      ("started_at", `Float usage.started_at);
      ("ended_at", `Float usage.ended_at);
      ("input_tokens", `Float usage.input_tokens);
      ("output_tokens", `Float usage.output_tokens);
      ("total_tokens", `Float (Ledger.total_tokens usage));
      ("result", `String usage.result);
    ]

let ledger_to_json (ledger : ledger) : Yojson.Safe.t =
  `Assoc
    [
      ("version", `Int ledger.version);
      ("windows", `List (List.map window_to_json ledger.windows));
      ("usage_events", `List (List.map usage_to_json ledger.usage_events));
      ("policy", policy_to_json ledger.policy);
    ]

let ledger_view_to_json (ledger : ledger) : Yojson.Safe.t =
  let windows =
    List.map (window_view_to_json ~events:ledger.usage_events) ledger.windows
  in
  match ledger_to_json ledger with
  | `Assoc fields -> `Assoc (fields @ [ ("windows", `List windows) ])
  | other -> other

let usage_report_window_to_json (window : Report.window_report) : Yojson.Safe.t =
  `Assoc
    [
      ("window_id", `String window.window_id);
      ("provider", `String window.provider);
      ("kind", `String (window_kind_to_string window.kind));
      ("starts_at", `Float window.starts_at);
      ("ends_at", `Float window.ends_at);
      ("capacity_tokens", `Float window.capacity_tokens);
      ("used_tokens", `Float window.used_tokens);
      ("remaining_tokens", `Float window.remaining_tokens);
      ("usage_events", `Int window.usage_events);
      ("burn_tokens_per_hour", optional_float window.burn_tokens_per_hour);
      ("exhausts_at", optional_float window.exhausts_at);
    ]

let usage_report_to_json (report : Report.report) : Yojson.Safe.t =
  `Assoc
    [
      ("generated_at", `Float report.generated_at);
      ("windows", `List (List.map usage_report_window_to_json report.windows));
      ("recent_events", `List (List.map usage_to_json report.recent_events));
    ]
