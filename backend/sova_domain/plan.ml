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

let build_advisory_plan ~(tasks : task_projection list) ~(windows : resource_window list) ~(policy : policy) ~now =
  let candidates =
    tasks |> List.filter is_open
    |> List.map (fun (task : task_projection) ->
           let score, extra_reasons = Priority.score_task ~now task in
           let token_p50, token_p80 = estimate policy task in
           {
             source = task.source;
             external_id = task.external_id;
             ref = task.ref;
             title = task.title;
             priority = task.priority;
             score;
             token_p50;
             token_p80;
             due_at = task.due_at;
             reason_codes = extra_reasons;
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
    | Some window -> window.capacity_tokens -. Option.value ~default:0.0 window.used_tokens
  in
  let selected = ref [] in
  let deferred = ref [] in
  let window_index = ref 0 in
  let remaining =
    ref (if usable_windows = [] then 0.0 else window_capacity 0)
  in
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
  let explanation =
    if candidates = [] then "Нет открытых задач для планирования."
    else if usable_windows = [] then
      "Нет доступных ресурсных окон. Добавьте окно, чтобы задачи попали в план."
    else if selected_tasks = [] then
      "Задачи отложены: не хватает токенов или сработал защищённый резерв."
    else
      "Задачи отсортированы по приоритету, сроку и доступному токенному бюджету; P2/P3 не расходуют защищённый резерв."
  in
  {
    id = next_plan_id now;
    created_at = now;
    selected_tasks;
    deferred_tasks = List.rev !deferred;
    explanation;
  }
