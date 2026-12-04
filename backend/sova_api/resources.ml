let ( let* ) promise callback = Lwt.bind promise callback

let respond ?(status = `OK) json =
  Dream.json ~status (Yojson.Safe.to_string json)

let error_json message =
  `Assoc [ ("status", `String "error"); ("error", `String message) ]

let parse_body request =
  let* body = Dream.body request in
  match Yojson.Safe.from_string body with
  | json -> Lwt.return (Ok json)
  | exception Yojson.Json_error message ->
      Lwt.return (Error ("тело не разобрано: " ^ message))

let respond_error message =
  respond ~status:`Bad_Request (error_json message)

let ledger _request =
  match Sova_ledger.Store.load (Sova_ledger.Store.default_path ()) with
  | Ok ledger -> respond (Sova_ledger.Json.ledger_to_json ledger)
  | Error message -> respond ~status:`Internal_Server_Error (error_json message)

let add_window request =
  let* parsed = parse_body request in
  match parsed with
  | Error message -> respond_error message
  | Ok json -> (
      match Plan.window json with
      | Error message -> respond_error message
      | Ok window ->
          let path = Sova_ledger.Store.default_path () in
          let outcome =
            Sova_ledger.Store.update path ~callback:(fun ledger ->
                match Sova_ledger.Ledger.add_window ledger window with
                | Error error -> Error error
                | Ok next -> Ok (next, Sova_ledger.Json.window_to_json window))
          in
          match outcome with
          | Ok json -> respond json
          | Error message -> respond ~status:`Conflict (error_json message))

let usage_json json =
  let ( let* ) = Result.bind in
  let open Result in
  let* id = Json.string_field json "id" in
  let* provider = Json.string_field json "provider" in
  let source =
    match Json.string_field json "source" with
    | Ok value -> Ok value
    | Error error -> Error error
  in
  let* source = source in
  let* external_id = Json.string_field json "external_id" in
  let* window_id = Json.optional_string_field json "window_id" in
  let* started_at = Json.float_field json "started_at" in
  let* ended_at = Json.float_field json "ended_at" in
  let* input_tokens = Json.float_field json "input_tokens" in
  let* output_tokens = Json.float_field json "output_tokens" in
  let* result = Json.string_field json "result" in
  Ok
    Sova_domain.Types.
      {
        id;
        provider;
        source;
        external_id;
        window_id;
        started_at;
        ended_at;
        input_tokens;
        output_tokens;
        result;
      }

let record_usage request =
  let* parsed = parse_body request in
  match parsed with
  | Error message -> respond_error message
  | Ok json -> (
      match usage_json json with
      | Error message -> respond_error message
      | Ok usage ->
          let path = Sova_ledger.Store.default_path () in
          let outcome =
            Sova_ledger.Store.update path ~callback:(fun ledger ->
                match Sova_ledger.Ledger.record_usage ledger usage with
                | Error error -> Error error
                | Ok next -> Ok (next, Sova_ledger.Json.usage_to_json usage))
          in
          match outcome with
          | Ok json -> respond json
          | Error message -> respond ~status:`Conflict (error_json message))

let set_policy request =
  let* parsed = parse_body request in
  match parsed with
  | Error message -> respond_error message
  | Ok json -> (
      match Sova_ledger.Json.parse_policy json with
      | Error message -> respond_error message
      | Ok policy ->
          let path = Sova_ledger.Store.default_path () in
          let outcome =
            Sova_ledger.Store.update path ~callback:(fun ledger ->
                match Sova_ledger.Ledger.set_policy ledger policy with
                | Error error -> Error error
                | Ok next -> Ok (next, Sova_ledger.Json.policy_to_json policy))
          in
          match outcome with
          | Ok json -> respond json
          | Error message -> respond ~status:`Conflict (error_json message))

let preflight _request =
  let ( let* ) = Lwt.bind in
  let* response = Dream.empty `No_Content in
  let () =
    Dream.add_header response "Access-Control-Allow-Origin" "http://localhost:8610"
  in
  let () =
    Dream.add_header response "Access-Control-Allow-Methods" "GET, POST, OPTIONS"
  in
  let () =
    Dream.add_header response "Access-Control-Allow-Headers" "content-type"
  in
  Lwt.return response
