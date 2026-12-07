let respond ?(status = `OK) json =
  Dream.json ~status (Yojson.Safe.to_string json)

let error_json message =
  `Assoc [ ("status", `String "error"); ("error", `String message) ]

let ( let* ) promise callback = Lwt.bind promise callback

let config () =
  let base_url =
    match Sys.getenv_opt "DOSKA_URL" with
    | Some value when String.trim value <> "" -> Some (String.trim value)
    | _ -> None
  in
  match base_url with
  | Some base_url -> Ok base_url
  | None -> Error "нужен DOSKA_URL"

(* Токен всегда пользовательский: Sova не действует от служебной учётки,
   поэтому Doska видит и проверяет того же человека, который открыл UI. *)
let user_token request =
  match Auth.token request with
  | Some token -> Ok token
  | None -> Error "вход через Mattermost не выполнен"

let tasks : Dream.handler =
 fun _request ->
  match config () with
  | Error message ->
      respond ~status:`Service_Unavailable (error_json message)
  | Ok base_url -> (
      match user_token _request with
      | Error message -> respond ~status:`Unauthorized (error_json message)
      | Ok token ->
          let* outcome = Sova_doska.Client.list_tasks ~base_url ~token in
          match outcome with
          | Ok page ->
              let tasks = page.Sova_doska.Client.tasks in
              let status_count status =
                List.length (List.filter (fun (task : Sova_domain.Types.task_projection) -> task.status = status) tasks)
              in
              let counts =
                [
                  Sova_domain.Types.Backlog, "backlog";
                  Todo, "todo";
                  In_progress, "in_progress";
                  Blocked, "blocked";
                  Needs_input, "needs_input";
                  In_review, "in_review";
                  Done, "done";
                  Cancelled, "cancelled";
                ]
                |> List.map (fun (status, name) -> (name, `Int (status_count status)))
              in
              respond
                (`Assoc
                  [
                    ("source", `String "doska");
                    ("count", `Int (List.length tasks));
                    ("truncated", `Bool page.Sova_doska.Client.truncated);
                    ("counts", `Assoc counts);
                    ("items", `List (List.map Plan.task_projection_to_json tasks));
                  ])
          | Error message ->
              respond ~status:`Bad_Gateway (error_json ("Doska недоступен: " ^ message))
      )

let plan : Dream.handler =
 fun _request ->
  match config () with
  | Error message ->
      respond ~status:`Service_Unavailable (error_json message)
  | Ok base_url -> (
      match user_token _request with
      | Error message -> respond ~status:`Unauthorized (error_json message)
      | Ok token ->
          let* outcome = Sova_doska.Client.list_tasks ~base_url ~token in
          match outcome with
          | Error message ->
              respond ~status:`Bad_Gateway (error_json ("Doska недоступен: " ^ message))
          | Ok page -> (
              match Sova_ledger.Store.load (Sova_ledger.Store.default_path ()) with
              | Error message ->
                  respond ~status:`Internal_Server_Error
                    (error_json ("ledger недоступен: " ^ message))
              | Ok ledger ->
                  (* Усечение источника — деградация плана, а не тайна:
                     флаг идёт в PlanVersion и виден в UI. *)
                  let degraded =
                    if page.Sova_doska.Client.truncated then [ "tasks_truncated" ] else []
                  in
                  let plan =
                    Sova_domain.Plan.build_advisory_plan
                      ~tasks:page.Sova_doska.Client.tasks
                      ~windows:ledger.windows
                      ~usage_events:ledger.usage_events
                      ~policy:ledger.policy
                      ~now:(Unix.gettimeofday ())
                      ~degraded
                  in
                  let plan_json = Plan.plan_to_json plan in
                  (* История — best effort: отказ записи не отменяет совет,
                     но обязан быть видимым в журнале сервера. *)
                  (match History.append (History.default_path ()) plan_json with
                  | Ok () -> ()
                  | Error error ->
                      Printf.eprintf "plan history append failed: %s\n%!" error);
                  respond plan_json))
