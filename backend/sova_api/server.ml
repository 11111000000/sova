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

(* Один origin — и API, и статика: фронтенд ходит по относительным путям без
   CORS-танцев. Nix-пакет собирается без ../frontend, поэтому UI включается
   только когда дерево найдено; API продолжает работать без него. *)
let web_root () =
  let has_index root = Sys.file_exists (Filename.concat root "index.html") in
  let env_root =
    match Sys.getenv_opt "SOVA_WEB_ROOT" with
    | Some root when String.trim root <> "" -> Some (String.trim root)
    | _ -> None
  in
  let candidates =
    match env_root with Some root -> [ root ] | None -> []
    @ [ "frontend/apps/web"; "../frontend/apps/web"; "apps/web"; "." ]
  in
  List.find_opt has_index candidates

(* Публичная конфигурация: только origin источника входа. Секретов и путей
   здесь нет — без неё UI не знает, куда вести человека на вход. Origin
   переопределяется SOVA_DOSKA_ORIGIN; умолчание — estate-домен. *)
let doska_origin () =
  match Sys.getenv_opt "SOVA_DOSKA_ORIGIN" with
  | Some value when String.trim value <> "" -> String.trim value
  | _ -> "https://doska.sibres.tech"

let config _request = respond (`Assoc [ ("doska_origin", `String (doska_origin ())) ])

(* Dream.static отклоняет пустой путь, поэтому корень отдаём явно. *)
let serve_index root _request =
  let path = Filename.concat root "index.html" in
  let text =
    try
      let ic = open_in_bin path in
      let length = in_channel_length ic in
      let content = really_input_string ic length in
      close_in ic;
      Some content
    with Sys_error _ -> None
  in
  match text with
  | None -> Dream.respond ~status:`Not_Found ""
  | Some content -> Dream.html content

let routes =
  [
    Dream.get "/healthz" healthz;
    Dream.get "/api/v1/version" version;
    (* На прод-домене диагностика за auth-guard: она называет пути и
       доступность инфраструктуры. Живость для всех — /healthz. *)
    Dream.get "/api/v1/system/diagnostics" (Auth.require_doska_user Diagnostics.handler);
    Dream.get "/api/v1/config" config;
    Dream.post "/api/v1/plan" (Auth.require_doska_user plan);
    Dream.get "/api/v1/doska/tasks" (Auth.require_doska_user Doska.tasks);
    Dream.get "/api/v1/doska/plan" (Auth.require_doska_user Doska.plan);
    Dream.options "/api/v1/doska/tasks" Cors.preflight;
    Dream.options "/api/v1/doska/plan" Cors.preflight;
    Dream.options "/api/v1/resources/ledger" Cors.preflight;
    Dream.options "/api/v1/resources/windows" Cors.preflight;
    Dream.options "/api/v1/resources/usage" Cors.preflight;
    Dream.options "/api/v1/resources/policy" Cors.preflight;
    Dream.get "/api/v1/resources/usage-report" (Auth.require_doska_user Resources.usage_report);
    Dream.get "/api/v1/plans" (Auth.require_doska_user History.list_handler);
    Dream.post "/api/v1/plans/accept" (Auth.require_doska_user History.accept_handler);
    Dream.get "/api/v1/plans/acceptances" (Auth.require_doska_user History.list_acceptances_handler);
    Dream.options "/api/v1/plans/accept" Cors.preflight;
    Dream.options "/api/v1/plans/acceptances" Cors.preflight;
    Dream.options "/api/v1/resources/usage-report" Cors.preflight;
    Dream.options "/api/v1/plans" Cors.preflight;
    Dream.get "/api/v1/resources/ledger" (Auth.require_doska_user Resources.ledger);
    Dream.post "/api/v1/resources/windows" (Auth.require_doska_user Resources.add_window);
    Dream.post "/api/v1/resources/usage" (Auth.require_doska_user Resources.record_usage);
    Dream.post "/api/v1/resources/policy" (Auth.require_doska_user Resources.set_policy);
  ]
  @ (match web_root () with
    | Some root ->
        (* Статика без валидаторов: браузер кэширует эвристически и подсовывает
           старый JS после деплоя. no-store гарантирует свежую версию. *)
        let static_no_cache request =
          let* response = Dream.static root request in
          let () =
            Dream.add_header response "Cache-Control" "no-cache, no-store, must-revalidate"
          in
          Lwt.return response
        in
        [ Dream.get "/" (serve_index root); Dream.get "/**" static_no_cache ]
    | None -> [])

let handler request =
  let* response = Dream.router routes request in
  Lwt.return (Cors.add_cors response request)

let run port = Dream.run ~interface:"127.0.0.1" ~port handler
