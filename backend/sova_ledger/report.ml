open Sova_domain.Types

(* Отчёт по расходу — чистая агрегация фактов ledger. Никакой выдуманной
   точности: burn rate считается только по окнам, которые уже начались,
   прогноз исчерпания существует только при положительном расходе.
   Будущее окно честно сообщает «данных нет». *)

type window_report = {
  window_id : string;
  provider : string;
  kind : window_kind;
  starts_at : float;
  ends_at : float;
  capacity_tokens : float;
  used_tokens : float;
  remaining_tokens : float;
  usage_events : int;
  burn_tokens_per_hour : float option;
  exhausts_at : float option;
}

type report = {
  generated_at : float;
  windows : window_report list;
  recent_events : usage_event list;
}

let recent_limit = 20

(* Событие принадлежит окну, если оно явно на него ссылается, либо ссылается
   на None и попадает в окно по провайдеру и времени — так же, как при записи. *)
let event_in_window (event : usage_event) (window : resource_window) =
  match event.window_id with
  | Some id -> String.equal id window.id
  | None ->
      String.equal event.provider window.provider
      && event.started_at >= window.starts_at
      && event.ended_at <= window.ends_at

let window_report ~now (window : resource_window) (events : usage_event list) =
  let used = Option.value ~default:0.0 window.used_tokens in
  let remaining = window.capacity_tokens -. used in
  let matched = List.filter (fun event -> event_in_window event window) events in
  let started = now >= window.starts_at in
  let elapsed_seconds = if started then Float.max 0.0 (Float.min now window.ends_at) -. window.starts_at else 0.0 in
  let burn =
    if started && elapsed_seconds > 0.0 then Some (used /. elapsed_seconds *. 3600.0)
    else None
  in
  let exhausts_at =
    match burn with
    | Some rate when rate > 0.0 && remaining > 0.0 ->
        Some (now +. remaining /. (rate /. 3600.0))
    | _ -> None
  in
  {
    window_id = window.id;
    provider = window.provider;
    kind = window.kind;
    starts_at = window.starts_at;
    ends_at = window.ends_at;
    capacity_tokens = window.capacity_tokens;
    used_tokens = used;
    remaining_tokens = remaining;
    usage_events = List.length matched;
    burn_tokens_per_hour = burn;
    exhausts_at;
  }

let report ~now (ledger : Sova_domain.Types.ledger) =
  let events = ledger.usage_events in
  let windows =
    ledger.windows
    |> List.sort (fun (a : resource_window) (b : resource_window) -> compare a.starts_at b.starts_at)
    |> List.map (fun window -> window_report ~now window events)
  in
  let recent =
    events
    |> List.sort (fun (a : usage_event) (b : usage_event) -> compare b.started_at a.started_at)
    |> List.filteri (fun index _ -> index < recent_limit)
  in
  { generated_at = now; windows; recent_events = recent }
