let ( let* ) result f = Result.bind result f

open Sova_domain.Types

let default_policy =
  {
    max_active_tasks = 3;
    protected_tokens = 20000.0;
    default_token_p50 = 5000.0;
    default_token_p80 = 12000.0;
  }

let current_version = 2

let default =
  { version = current_version; windows = []; usage_events = []; policy = default_policy }

let remaining_tokens ~(events : usage_event list) (window : resource_window) =
  window.capacity_tokens -. Sova_domain.Plan.window_used_tokens window events

let total_tokens event = event.input_tokens +. event.output_tokens

(* Явные правила миграции (gap-анализ 2): v1 хранил used_tokens в окнах и
   терял его при парсинге v2-типов — это допустимо, потому что в v1 факт и
   число писались одной операцией и всегда согласованы. Более новый файл,
   чем знает Sova, — ошибка, а не тихая попытка разобрать. *)
let migrate (ledger : ledger) : (ledger, string) result =
  match ledger.version with
  | 1 -> Ok { ledger with version = current_version }
  | 2 -> Ok ledger
  | version ->
      Error
        (Printf.sprintf
           "ledger версии %d новее Sova (поддерживается до v%d) — обнови Sova"
           version current_version)

let overlaps a b = a.starts_at < b.ends_at && b.starts_at < a.ends_at

let windows_of (ledger : Sova_domain.Types.ledger) : resource_window list =
  match ledger with { windows; _ } -> windows

let usage_events_of (ledger : Sova_domain.Types.ledger) : usage_event list =
  match ledger with { usage_events; _ } -> usage_events

let validate_policy policy =
  if policy.max_active_tasks <= 0 then Error "policy.max_active_tasks должно быть положительным"
  else if policy.protected_tokens < 0.0 then Error "policy.protected_tokens не может быть отрицательным"
  else if policy.default_token_p50 < 0.0 then Error "policy.default_token_p50 не может быть отрицательным"
  else if policy.default_token_p80 < 0.0 then Error "policy.default_token_p80 не может быть отрицательным"
  else if policy.default_token_p80 < policy.default_token_p50 then
    Error "policy.default_token_p80 не может быть меньше p50"
  else Ok ()

let add_window (ledger : Sova_domain.Types.ledger) (window : resource_window) : (Sova_domain.Types.ledger, string) result =
  if window.starts_at >= window.ends_at then Error "Окно: starts_at должен быть раньше ends_at"
  else if window.capacity_tokens < 0.0 then Error "Окно: capacity_tokens не может быть отрицательным"
  else if List.exists (fun (item : resource_window) -> String.equal item.id window.id) (windows_of ledger) then
    Error (Printf.sprintf "Окно с id %s уже существует" window.id)
  else if
    List.exists
      (fun (item : resource_window) ->
        String.equal item.provider window.provider
        && item.kind = window.kind
        && overlaps item window)
      (windows_of ledger)
  then
    Error
      (Printf.sprintf
         "Окно %s/%s пересекается с существующим окном того же вида"
         window.provider
         (Sova_domain.Types.window_kind_to_string window.kind))
  else Ok { ledger with windows = window :: (windows_of ledger) }

(* Явный window_id — это доверенная ссылка только после проверки: провайдер
   и время события обязаны принадлежать окну, иначе расход уйдёт в чужую квоту. *)
let matching_window (ledger : Sova_domain.Types.ledger) (event : usage_event) :
  (resource_window, string) result =
  match event.window_id with
  | Some id -> (
     match List.find_opt (fun (window : resource_window) -> String.equal window.id id) (windows_of ledger) with
     | None -> Error (Printf.sprintf "UsageEvent: окно с id %s не найдено" id)
     | Some window ->
         if not (String.equal window.provider event.provider) then
           Error
             (Printf.sprintf
                "UsageEvent: провайдер события %s не совпадает с окном %s (%s)"
                event.provider id window.provider)
         else if event.started_at < window.starts_at || event.ended_at > window.ends_at then
           Error (Printf.sprintf "UsageEvent: событие вне границ окна %s" id)
         else Ok window)
  | None ->
      (windows_of ledger)
      |> List.filter (fun (window : resource_window) ->
             String.equal window.provider event.provider
             && event.started_at >= window.starts_at
             && event.ended_at <= window.ends_at)
      |> List.sort (fun (a : resource_window) (b : resource_window) -> compare a.starts_at b.starts_at)
      |> List.rev
      |> (function
         | [] -> Error "UsageEvent: не найдено подходящее ресурсное окно"
         | latest :: _ -> Ok latest)

let record_usage (ledger : Sova_domain.Types.ledger) (event : usage_event) : (Sova_domain.Types.ledger, string) result =
  if event.started_at > event.ended_at then
    Error "UsageEvent: started_at должен быть не позже ended_at"
  else if event.input_tokens < 0.0 || event.output_tokens < 0.0 then
    Error "UsageEvent: расход токенов не может быть отрицательным"
  else if String.equal (String.trim event.id) "" then Error "UsageEvent: пустой id"
  else if List.exists (fun (item : usage_event) -> String.equal item.id event.id) (usage_events_of ledger) then
    Error (Printf.sprintf "UsageEvent с id %s уже существует" event.id)
  else
    let* _window = matching_window ledger event in
    (* Инвариант 4: факт добавляется, окно не мутируется — расход всегда
       пересчитывается из usage_events. *)
    Ok { ledger with usage_events = event :: (usage_events_of ledger) }

let set_policy (ledger : Sova_domain.Types.ledger) (policy : policy) : (Sova_domain.Types.ledger, string) result =
  let* () = validate_policy policy in
  Ok { ledger with policy }
