(* Диагностика — намеренно без auth-guard: сервер слушает только 127.0.0.1,
   а наблюдать за здоровьем нужно именно тогда, когда вход через Doska
   сломан. Здесь нет персональных данных: факт доступности, путь и размеры
   ledger, версия. Токен никогда не возвращается. *)

let started_at = Unix.gettimeofday ()

let respond ?(status = `OK) json =
  Dream.json ~status (Yojson.Safe.to_string json)

let error_json message =
  `Assoc [ ("status", `String "error"); ("error", `String message) ]

let handler _request =
  let now = Unix.gettimeofday () in
  let configured = match Doska.config () with Ok _ -> true | Error _ -> false in
  let base_url = Auth.base_url () in
  let ( let* ) = Lwt.bind in
  let* probe = Sova_doska.Client.probe ~base_url in
  let path = Sova_ledger.Store.default_path () in
  let ledger_exists = Sys.file_exists path in
  let ledger =
    match Sova_ledger.Store.load path with
    | Ok ledger ->
        `Assoc
          [
            ("path", `String path);
            ("exists", `Bool ledger_exists);
            ("windows", `Int (List.length (Sova_ledger.Ledger.windows_of ledger)));
            ("usage_events", `Int (List.length (Sova_ledger.Ledger.usage_events_of ledger)));
            ("error", `Null);
          ]
    | Error message ->
        `Assoc
          [
            ("path", `String path);
            ("exists", `Bool ledger_exists);
            ("windows", `Int 0);
            ("usage_events", `Int 0);
            ("error", `String message);
          ]
  in
  respond
    (`Assoc
      [
        ("service", `String Sova_version.Version.name);
        ("version", `String Sova_version.Version.version);
        ("mode", `String "advisory");
        ("uptime_seconds", `Float (now -. started_at));
        ("now", `Float now);
        ("doska",
          `Assoc
            [
              ("configured", `Bool configured);
              ("base_url", `String base_url);
              ("reachable", `Bool probe.Sova_doska.Client.reachable);
              ("detail", `String probe.Sova_doska.Client.detail);
            ]);
        ("ledger", ledger);
      ])
