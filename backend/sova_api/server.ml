let ( let* ) promise callback = Lwt.bind promise callback

let respond ?(status = `OK) json =
  Dream.json ~status (Yojson.Safe.to_string json)

let error_json message =
  `Assoc [ ("status", `String "error"); ("error", `String message) ]

let healthz _request =
  respond (`Assoc [ ("status", `String "ok"); ("service", `String Sova_version.Version.name) ])

let version _request =
  respond
    (`Assoc
      [
        ("service", `String Sova_version.Version.name);
        ("version", `String Sova_version.Version.version);
        ("mode", `String "advisory");
      ])

let plan request =
  let* body = Dream.body request in
  match Yojson.Safe.from_string body with
  | json -> (
      match Plan.build json with
      | Ok plan -> respond (Plan.plan_to_json plan)
      | Error message -> respond ~status:`Bad_Request (error_json message))
  | exception Yojson.Json_error message ->
      respond ~status:`Bad_Request (error_json ("тело не разобрано: " ^ message))

let routes =
  [
    Dream.get "/healthz" healthz;
    Dream.get "/api/v1/version" version;
    Dream.post "/api/v1/plan" plan;
    Dream.get "/api/v1/doska/tasks" Doska.tasks;
    Dream.get "/api/v1/doska/plan" Doska.plan;
    Dream.options "/api/v1/doska/tasks" Resources.preflight;
    Dream.options "/api/v1/doska/plan" Resources.preflight;
    Dream.options "/api/v1/resources/ledger" Resources.preflight;
    Dream.options "/api/v1/resources/windows" Resources.preflight;
    Dream.options "/api/v1/resources/usage" Resources.preflight;
    Dream.options "/api/v1/resources/policy" Resources.preflight;
    Dream.get "/api/v1/resources/ledger" Resources.ledger;
    Dream.post "/api/v1/resources/windows" Resources.add_window;
    Dream.post "/api/v1/resources/usage" Resources.record_usage;
    Dream.post "/api/v1/resources/policy" Resources.set_policy;
  ]
let allowed_origin = function
  | Some ("http://localhost:8610" | "http://127.0.0.1:8610") -> true
  | _ -> false

let add_cors response request =
  match Dream.header request "origin" with
  | Some origin when allowed_origin (Some origin) ->
      let () =
        Dream.add_header response "Access-Control-Allow-Origin" origin
      in
      let () = Dream.add_header response "Vary" "Origin" in
      response
  | _ -> response

let handler request =
  let* response = Dream.router routes request in
  Lwt.return (add_cors response request)

let run port = Dream.run ~interface:"127.0.0.1" ~port handler
