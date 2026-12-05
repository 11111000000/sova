open Sova_domain.Types

let now = 1764859200.0

let window ?(id = "w5h") ?(provider = "openai") ?(used = None) () =
  {
    id;
    provider;
    kind = Five_hour;
    starts_at = now -. 3600.0;
    ends_at = now +. 3600.0;
    capacity_tokens = 10000.0;
    used_tokens = used;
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
    ( "usage обновляет подходящее окно",
      `Quick,
      fun () ->
        let ledger = Sova_ledger.Ledger.default in
        match Sova_ledger.Ledger.add_window ledger (window ()) with
        | Error error -> Alcotest.fail error
        | Ok ledger -> (
            match Sova_ledger.Ledger.record_usage ledger (usage ()) with
            | Error error -> Alcotest.fail error
            | Ok ledger ->
                Alcotest.(check int) "events" 1 (List.length ledger.usage_events);
                match ledger.windows with
                | [window] ->
                    Alcotest.(check bool)
                      "used"
                      true
                      (Float.equal 400.0 (Option.value ~default:0.0 window.used_tokens))
                | _ -> Alcotest.fail "ожидалось одно окно") );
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
            assignee_id = None;
          }
        in
        let policy = { max_active_tasks = 1; protected_tokens = 8000.0; default_token_p50 = 1000.0; default_token_p80 = 2000.0 } in
        let plan =
          Sova_domain.Plan.build_advisory_plan ~tasks:[task] ~windows:[window ()] ~policy ~now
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
  ]

let () = Alcotest.run "sova_ledger" [ ( "resource ledger", tests ) ]
