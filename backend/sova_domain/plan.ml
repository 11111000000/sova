open Types

let rank = function P0 -> 0 | P1 -> 1 | P2 -> 2 | P3 -> 3

(* Планируем только работу, на которую можно тратить ресурсы сейчас.
   In_review и Blocked ждут человека или разблокировки — это Attention Broker,
   а не токенное окно; Done/Cancelled терминальны. *)
let is_open (task : task_projection) =
  match task.status with
  | Todo | Backlog | In_progress | Needs_input -> true
  | Blocked | In_review | Done | Cancelled -> false

let estimate policy (task : task_projection) =
  let p50 = match task.token_p50 with Some x -> x | None -> policy.default_token_p50 in
  let p80 = match task.token_p80 with Some x -> x | None -> policy.default_token_p80 in
  (p50, p80)

(* Провенанс оценки — производная величина: источник дал число или его
   подставила политика. Default обязан быть виден в reason codes — тихая
   константа это путь к фальшивой точности (ADR 0006). *)
let estimate_provenance (task : task_projection) =
  match (task.token_p50, task.token_p80) with
  | Some _, Some _ -> External
  | _ -> Default

(* Событие принадлежит окну так же, как при записи: явная ссылка или
   совпадение провайдера с вложенностью времени. Логика живёт в домене,
   потому что это правило модели, а не хранилища. *)
let usage_in_window (event : usage_event) (window : resource_window) =
  match event.window_id with
  | Some id -> String.equal id window.id
  | None ->
      String.equal event.provider window.provider
      && event.started_at >= window.starts_at
      && event.ended_at <= window.ends_at

let event_tokens (event : usage_event) = event.input_tokens +. event.output_tokens

(* Инвариант 4: расход окна — вывод из фактов, а не сохранённое число. *)
let window_used_tokens (window : resource_window) (events : usage_event list) =
  events
  |> List.filter (fun event -> usage_in_window event window)
  |> List.fold_left (fun total event -> total +. event_tokens event) 0.0

let compare_float_option a b =
  match (a, b) with
  | None, None -> 0
  | None, Some _ -> 1
  | Some _, None -> -1
  | Some a, Some b -> compare a b

let compare_planned a b =
  let by_score = compare b.score a.score in
  if by_score <> 0 then by_score
  else
    let by_priority = compare (rank a.priority) (rank b.priority) in
    if by_priority <> 0 then by_priority
    else
      let by_due = compare_float_option a.due_at b.due_at in
      if by_due <> 0 then by_due
      else compare (a.source, a.external_id) (b.source, a.external_id)

(* UI и API могут построить несколько планов за одну секунду; одних секунд
   недостаточно для уникального id. Счётчик монотонен внутри процесса, а
   секунды отличают планы между перезапусками. *)
let plan_sequence = ref 0

let next_plan_id now =
  incr plan_sequence;
  Printf.sprintf "plan_%.0f_%d" now !plan_sequence

let sum_options values =
  List.fold_left
    (fun total value ->
      match (total, value) with
      | Some acc, Some x -> Some (acc +. x)
      | _ -> None)
    (Some 0.0)
    values

let build_advisory_plan ~(tasks : task_projection list)
    ~(windows : resource_window list) ~(usage_events : usage_event list)
    ~(policy : policy) ~now ~(degraded : string list) =
  let candidates =
    tasks |> List.filter is_open
    |> List.map (fun (task : task_projection) ->
           let score, extra_reasons = Priority.score_task ~now task in
           let token_p50, token_p80 = estimate policy task in
           let provenance_reasons =
             match estimate_provenance task with
             | Default -> [ "estimate:default" ]
             | _ -> []
           in
           {
             source = task.source;
             external_id = task.external_id;
             ref = task.ref;
             title = task.title;
             priority = task.priority;
             score;
             token_p50;
             token_p80;
             agent_hours_p80 = task.agent_hours_p80;
             due_at = task.due_at;
             reason_codes = extra_reasons @ provenance_reasons;
           })
    |> List.sort compare_planned
  in
  let usable_windows =
    windows
    |> List.filter (fun window -> window.ends_at > now)
    |> List.sort (fun a b -> compare a.starts_at b.starts_at)
  in
  let window_capacity index =
    match List.nth_opt usable_windows index with
    | None -> 0.0
    | Some window -> window.capacity_tokens -. window_used_tokens window usage_events
  in
  let selected = ref [] in
  let deferred = ref [] in
  let window_index = ref 0 in
  let remaining =
    ref (if usable_windows = [] then 0.0 else window_capacity 0)
  in
  (* Раскладка осознанно жадная (ADR 0006): задачи идут по убыванию score,
     не поместившаяся задача откладывается, а меньшие продолжают заполнять
     окно. Это может оставить окно недозаполненным против глобального
     оптимума — принятый trade-off advisory-плана, а не случайность. *)
  List.iter
    (fun task ->
      (* WIP-лимит человек задал политикой; его нарушение — не совет, а ошибка планировщика. *)
      if List.length !selected >= policy.max_active_tasks then
        deferred := { planned = task; reason = "max_active_tasks_reached" } :: !deferred
      else begin
        let rec next_window () =
          if !remaining <= 0.0 && !window_index < List.length usable_windows then begin
            incr window_index;
            remaining := window_capacity !window_index;
            next_window ()
          end
        in
        next_window ();
        if !window_index >= List.length usable_windows then
          deferred := { planned = task; reason = "no_resource_window" } :: !deferred
        else begin
          let low_priority = task.priority = P2 || task.priority = P3 in
          let reserve_guard =
            low_priority && (!remaining -. policy.protected_tokens) < task.token_p80
          in
          if reserve_guard then
            deferred := { planned = task; reason = "protected_budget_guard" } :: !deferred
          else if !remaining < task.token_p80 then
            deferred := { planned = task; reason = "not_enough_tokens_in_window" } :: !deferred
          else begin
            remaining := !remaining -. task.token_p80;
            selected := task :: !selected
          end
        end
      end)
    candidates;
  let selected_tasks = List.rev !selected in
  let tokens_bound =
    List.fold_left (fun total task -> total +. task.token_p80) 0.0 selected_tasks
  in
  let agent_hours_bound = sum_options (List.map (fun task -> task.agent_hours_p80) selected_tasks) in
  let protected_demand_p80 =
    candidates
    |> List.filter (fun task -> task.priority = P0 || task.priority = P1)
    |> List.fold_left (fun total task -> total +. task.token_p80) 0.0
  in
  let reserve_note =
    if protected_demand_p80 > 0.0 && policy.protected_tokens < protected_demand_p80 then
      Printf.sprintf
        " Защищённый резерв (%.0f) меньше спроса P0/P1 (%.0f) — человек должен пересмотреть политику."
        policy.protected_tokens protected_demand_p80
    else ""
  in
  let explanation =
    if candidates = [] then "Нет открытых задач для планирования."
    else if usable_windows = [] then
      "Нет доступных ресурсных окон. Добавьте окно, чтобы задачи попали в план."
    else if selected_tasks = [] then
      "Задачи отложены: не хватает токенов или сработал защищённый резерв."
    else
      Printf.sprintf
        "Задачи отсортированы по приоритету, сроку и доступному токенному бюджету; P2/P3 не расходуют защищённый резерв. Бюджет — консервативная верхняя граница (Σ p80), не p80 суммы.%s"
        reserve_note
  in
  {
    id = next_plan_id now;
    created_at = now;
    selected_tasks;
    deferred_tasks = List.rev !deferred;
    explanation;
    tokens_bound;
    agent_hours_bound;
    bound_kind = Conservative_upper_bound;
    protected_demand_p80;
    degraded;
  }
