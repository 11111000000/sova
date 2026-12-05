open Sova_domain.Types

let now = 1764859200.0

let window ?(id = "w1") ?(provider = "openai") ?(starts = now -. 3600.0) ?(ends = now +. 3600.0) ?(used = None) () =
  {
    id;
    provider;
    kind = Five_hour;
    starts_at = starts;
    ends_at = ends;
    capacity_tokens = 10000.0;
    used_tokens = used;
  }

let usage ?(id = "u1") ?(window_id = None) ?(started = now -. 600.0) ?(ended = now -. 300.0) () =
  {
    id;
    provider = "openai";
    source = "doska";
    external_id = "dsk-1";
    window_id;
    started_at = started;
    ended_at = ended;
    input_tokens = 300.0;
    output_tokens = 100.0;
    result = "completed";
  }

let ledger ?(windows = [window ()]) ?(events = []) () =
  {
    version = 1;
    windows;
    usage_events = events;
    policy = {
      max_active_tasks = 3;
      protected_tokens = 0.0;
      default_token_p50 = 1000.0;
      default_token_p80 = 2000.0;
    };
  }

let tests =
  [
    ( "burn rate считается по прошедшему времени активного окна",
      `Quick,
      fun () ->
        let ledger = ledger ~events:[usage ()] ~windows:[window ~used:(Some 400.0) ()] () in
        match Sova_ledger.Report.report ~now ledger with
        | report -> (
            match report.windows with
            | [window] ->
                (* used 400 за 3600 секунд → 400 токенов в час *)
                Alcotest.(check (option (float 1e-6)))
                  "burn"
                  (Some 400.0)
                  window.Sova_ledger.Report.burn_tokens_per_hour
            | _ -> Alcotest.fail "ожидалось одно окно") );
    ( "будущее окно честно сообщает отсутствие данных",
      `Quick,
      fun () ->
        let ledger = ledger ~windows:[window ~starts:(now +. 3600.0) ~ends:(now +. 7200.0) ()] () in
        match Sova_ledger.Report.report ~now ledger with
        | report -> (
            match report.windows with
            | [window] ->
                Alcotest.(check bool) "burn пустой" true
                  (Option.is_none window.Sova_ledger.Report.burn_tokens_per_hour);
                Alcotest.(check bool) "прогноз пустой" true
                  (Option.is_none window.Sova_ledger.Report.exhausts_at)
            | _ -> Alcotest.fail "ожидалось одно окно") );
    ( "прогноз исчерпания считается от положительного расхода",
      `Quick,
      fun () ->
        let ledger = ledger ~events:[usage ()] ~windows:[window ~used:(Some 400.0) ()] () in
        match Sova_ledger.Report.report ~now ledger with
        | report -> (
            match report.windows with
            | [window] ->
                (* remaining 9600 при 400/ч → 24 часа = now + 86400 *)
                Alcotest.(check (option (float 1e-6)))
                  "exhausts_at"
                  (Some (now +. 86400.0))
                  window.Sova_ledger.Report.exhausts_at
            | _ -> Alcotest.fail "ожидалось одно окно") );
    ( "событие без window_id попадает в окно по провайдеру и времени",
      `Quick,
      fun () ->
        let ledger =
          ledger
            ~windows:
              [
                window ~id:"w1" ~starts:(now -. 3600.0) ~ends:(now +. 3600.0) ();
                window ~id:"w2" ~provider:"anthropic" ~starts:(now -. 3600.0) ~ends:(now +. 3600.0) ();
              ]
            ~events:[usage ~window_id:None (); usage ~id:"u2" ~window_id:(Some "w2") ()]
            ()
        in
        match Sova_ledger.Report.report ~now ledger with
        | report ->
            let by_id window =
              match report.windows with
              | [first; second] -> if String.equal first.window_id window then first else second
              | _ -> failwith "ожидалось два окна"
            in
            Alcotest.(check int) "w1" 1 (by_id "w1").Sova_ledger.Report.usage_events;
            Alcotest.(check int) "w2" 1 (by_id "w2").Sova_ledger.Report.usage_events );
    ( "свежие события отсортированы от новых к старым",
      `Quick,
      fun () ->
        let ledger =
          ledger
            ~events:[usage ~id:"old" ~started:(now -. 3000.0) ~ended:(now -. 2900.0) (); usage ~id:"new" ()]
            ()
        in
        match Sova_ledger.Report.report ~now ledger with
        | report ->
            let ids = List.map (fun (event : usage_event) -> event.id) report.recent_events in
            Alcotest.(check (list string)) "порядок" [ "new"; "old" ] ids );
  ]

let () = Alcotest.run "sova_report" [ ( "usage report", tests ) ]
