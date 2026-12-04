let respond ?(status = `OK) json =
  Dream.json ~status (Yojson.Safe.to_string json)

let error_json message =
  `Assoc [ ("status", `String "error"); ("error", `String message) ]

let config () =
  let base_url =
    match Sys.getenv_opt "DOSKA_URL" with
    | Some value when String.trim value <> "" -> Some (String.trim value)
    | _ -> None
  in
  let token =
    match Sys.getenv_opt "DOSKA_TOKEN" with
    | Some value when String.trim value <> "" -> Some (String.trim value)
    | _ -> None
  in
  match (base_url, token) with
  | Some base_url, Some token -> Ok (base_url, token)
  | _ -> Error "нужны DOSKA_URL и DOSKA_TOKEN"

let tasks : Dream.handler =
 fun _request ->
  match config () with
  | Error message ->
      respond ~status:`Service_Unavailable (error_json message)
  | Ok (base_url, token) ->
      Lwt.bind
        (Sova_doska.Client.list_tasks ~base_url ~token)
        (fun outcome ->
          match outcome with
          | Ok tasks ->
              respond
                (`Assoc
                  [
                    ("source", `String "doska");
                    ("count", `Int (List.length tasks));
                    ( "items",
                      `List (List.map Plan.task_projection_to_json tasks) );
                  ])
          | Error message ->
              respond ~status:`Bad_Gateway (error_json ("Doska недоступен: " ^ message)))

let plan : Dream.handler =
 fun _request ->
  match config () with
  | Error message ->
      respond ~status:`Service_Unavailable (error_json message)
  | Ok (base_url, token) ->
      Lwt.bind
        (Sova_doska.Client.list_tasks ~base_url ~token)
        (fun outcome ->
          match outcome with
          | Error message ->
              respond ~status:`Bad_Gateway (error_json ("Doska недоступен: " ^ message))
          | Ok tasks -> (
              match Sova_ledger.Store.load (Sova_ledger.Store.default_path ()) with
              | Error message ->
                  respond ~status:`Internal_Server_Error
                    (error_json ("ledger недоступен: " ^ message))
              | Ok ledger ->
                  let plan =
                    Sova_domain.Plan.build_advisory_plan
                      ~tasks
                      ~windows:ledger.windows
                      ~policy:ledger.policy
                      ~now:(Unix.gettimeofday ())
                  in
                  respond (Plan.plan_to_json plan)))
