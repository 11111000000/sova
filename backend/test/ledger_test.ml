open Sova_domain.Types

let now = 1764859200.0

let window ?(id = "w5h") ?(provider = "openai") () =
  {
    id;
    provider;
    kind = Five_hour;
    starts_at = now -. 3600.0;
    ends_at = now +. 3600.0;
    capacity_tokens = 10000.0;
  }

let usage ?(id = "u1") ?(provider = "openai") ?(window_id = None) ?(started = now -. 600.0) ?(ended = now -. 300.0) () =
  {
    id;
    provider;
    source = "doska";
    external_id = "dsk-1";
    window_id;
    started_at = started;
    ended_at = ended;
    input_tokens = 300.0;
    output_tokens = 100.0;
    result = "completed";
  }

let tests =
  [
    ( "usage добавляет факт и не мутирует окно",
      `Quick,
      fun () ->
        let ledger = Sova_ledger.Ledger.default in
        match Sova_ledger.Ledger.add_window ledger (window ()) with
        | Error error -> Alcotest.fail error
        | Ok ledger -> (
            match Sova_ledger.Ledger.record_usage ledger (usage ()) with
            | Error error -> Alcotest.fail error
            | Ok ledger -> (
                (* Инвариант 4: расход — вывод из фактов, окно неизменно *)
                Alcotest.(check int) "events" 1 (List.length ledger.usage_events);
                (match ledger.windows with
                | [unchanged] ->
                    Alcotest.(check (float 1e-6)) "used выводится" 400.0
                      (Sova_domain.Plan.window_used_tokens unchanged ledger.usage_events)
                | _ -> Alcotest.fail "ожидалось одно окно");
                Alcotest.(check (float 1e-6)) "остаток из фактов" 9600.0
                  (Sova_ledger.Ledger.remaining_tokens ~events:ledger.usage_events (window ()))) ) );
    ( "повторный id usage отклоняется",
      `Quick,
      fun () ->
        let ledger = Sova_ledger.Ledger.default in
        let added =
          match Sova_ledger.Ledger.add_window ledger (window ()) with
          | Ok value -> Some value
          | Error _ -> None
        in
        let first =
          match added with
          | None -> None
          | Some ledger -> (
              match Sova_ledger.Ledger.record_usage ledger (usage ()) with
              | Ok value -> Some value
              | Error _ -> None)
        in
        match (added, first) with
        | Some _added_ledger, Some ledger -> (
            match Sova_ledger.Ledger.record_usage ledger (usage ()) with
            | Ok _ -> Alcotest.fail "дубликат usage не должен сохраняться"
            | Error _ -> ())
        | _ -> Alcotest.fail "подготовка фикстуры не удалась");
    ( "P2 не может расходовать защищённый резерв",
      `Quick,
      fun () ->
        let task =
          {
            source = Doska;
            external_id = "dsk-2";
            ref = "DSK-2";
            title = "task";
            status = Todo;
            priority = P2;
            due_at = None;
            token_p50 = Some 1000.0;
            token_p80 = Some 3000.0;
            agent_hours_p50 = None;
            agent_hours_p80 = None;
            assignee_id = None;
          }
        in
        let policy = { max_active_tasks = 1; protected_tokens = 8000.0; default_token_p50 = 1000.0; default_token_p80 = 2000.0 } in
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task] ~windows:[window ()] ~usage_events:[] ~policy ~now ~degraded:[]
        in
        match plan.deferred_tasks with
        | [deferred] -> Alcotest.(check string) "reason" "protected_budget_guard" deferred.reason
        | _ -> Alcotest.fail "ожидалась защита резерва" );
    ( "usage с window_id чужого провайдера отклоняется",
      `Quick,
      fun () ->
        let ledger = Sova_ledger.Ledger.default in
        let openai = window ~id:"w-openai" ~provider:"openai" () in
        let anthropic = window ~id:"w-anthropic" ~provider:"anthropic" () in
        match (Sova_ledger.Ledger.add_window ledger openai, Sova_ledger.Ledger.add_window ledger anthropic) with
        | Ok ledger, Ok _ledger -> (
            match
              Sova_ledger.Ledger.record_usage
                ledger
                (usage ~provider:"anthropic" ~window_id:(Some "w-openai") ())
            with
            | Error error -> Alcotest.(check bool) "reason" true (String.length error > 0)
            | Ok _ -> Alcotest.fail "usage не должен списываться в чужое окно")
        | _ -> Alcotest.fail "подготовка окон не удалась" );
    ( "usage вне границ окна с window_id отклоняется",
      `Quick,
      fun () ->
        let ledger = Sova_ledger.Ledger.default in
        match Sova_ledger.Ledger.add_window ledger (window ~id:"w-openai" ~provider:"openai" ()) with
        | Error error -> Alcotest.fail error
        | Ok ledger -> (
            match
              Sova_ledger.Ledger.record_usage
                ledger
                (usage ~window_id:(Some "w-openai") ~started:(now -. 7200.0) ~ended:(now -. 7000.0) ())
            with
            | Error error -> Alcotest.(check bool) "reason" true (String.length error > 0)
            | Ok _ -> Alcotest.fail "usage вне окна не должен сохраняться") );
    ( "ledger v1 мигрирует в v2, файл из будущего отвергается",
      `Quick,
      fun () ->
        let v1 = { Sova_ledger.Ledger.default with version = 1 } in
        (match Sova_ledger.Ledger.migrate v1 with
        | Ok migrated -> Alcotest.(check int) "version" 2 migrated.version
        | Error error -> Alcotest.fail error);
        let future = { Sova_ledger.Ledger.default with version = 3 } in
        (match Sova_ledger.Ledger.migrate future with
        | Error error -> Alcotest.(check bool) "reason" true (String.length error > 0)
        | Ok _ -> Alcotest.fail "ledger из будущего не должен разбираться молча") );
    ( "store бэкапит ledger перед перезаписью",
      `Quick,
      fun () ->
        let dir = Filename.temp_file "sova-backup-test" "" in
        Sys.remove dir;
        Unix.mkdir dir 0o700;
        let path = Filename.concat dir "ledger.json" in
        let save () = Sova_ledger.Store.save path Sova_ledger.Ledger.default in
        (match save () with
        | Error error -> Alcotest.fail error
        | Ok () -> (
            (* первая запись: бэкапов ещё нет *)
            (match save () with
            | Error error -> Alcotest.fail error
            | Ok () -> (
                let backups = Filename.concat dir "backups" in
                let entries =
                  if Sys.file_exists backups then
                    Array.to_list (Sys.readdir backups)
                    |> List.filter (fun entry -> String.ends_with ~suffix:".bak" entry)
                  else []
                in
                Alcotest.(check bool) "один бэкап после второй записи" true (List.length entries = 1);
                (match Sys.readdir dir |> Array.to_list |> List.filter (fun entry -> String.equal entry "ledger.json") with
                | [_] -> ()
                | _ -> Alcotest.fail "ожидался один ledger.json")))) ) );
  ]

let () = Alcotest.run "sova_ledger" [ ( "resource ledger", tests ) ]
