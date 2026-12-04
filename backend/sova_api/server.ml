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
  ]
let handler = Dream.router routes

let run port = Dream.run ~interface:"127.0.0.1" ~port handler
