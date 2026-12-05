open Sova_domain.Types

let now = 1764859200.0

let task ?(status = Todo) ?(priority = P2) ?(token_p80 = 2000.0) ref =
  {
    source = Doska;
    external_id = ref;
    ref;
    title = ref;
    status;
    priority;
    due_at = None;
    token_p50 = Some 1000.0;
    token_p80 = Some token_p80;
    assignee_id = None;
  }

let window ?(capacity = 10000.0) () =
  { id = "w1"; provider = "test"; kind = Manual; starts_at = now -. 3600.0; ends_at = now +. 3600.0; capacity_tokens = capacity; used_tokens = None }

let policy ?(protected = 0.0) () =
  { max_active_tasks = 3; protected_tokens = protected; default_token_p50 = 1000.0; default_token_p80 = 2000.0 }

let refs plan = List.map (fun task -> task.ref) plan.selected_tasks

let tests =
  [
    ( "P0 идёт раньше P1",
      `Quick,
      fun () ->
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~priority:P1 "DSK-1"; task ~priority:P0 "DSK-2"]
            ~windows:[window ()] ~policy:(policy ()) ~now
        in
        Alcotest.(check (list string)) "порядок" [ "DSK-2"; "DSK-1" ] (refs plan) );
    ( "P2 не расходует защищённый резерв",
      `Quick,
      fun () ->
        let policy = policy ~protected:8000.0 () in
        let plan =
          Sova_domain.Plan.build_advisory_plan ~tasks:[task ~token_p80:3000.0 "DSK-1"]
            ~windows:[window ()] ~policy ~now
        in
        match plan.deferred_tasks with
        | [deferred] -> Alcotest.(check string) "причина" "protected_budget_guard" deferred.reason
        | _ -> Alcotest.fail "ожидалась одна отложенная задача" );
    ( "Закрытые задачи не планируются",
      `Quick,
      fun () ->
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~status:Done "DSK-1"; task ~status:Cancelled "DSK-2"]
            ~windows:[window ()] ~policy:(policy ()) ~now
        in
        Alcotest.(check int) "выбрано" 0 (List.length plan.selected_tasks) );
    ( "In_progress планируется, In_review и Blocked — нет",
      `Quick,
      fun () ->
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:
              [
                task ~status:In_progress "DSK-1";
                task ~status:In_review "DSK-2";
                task ~status:Blocked "DSK-3";
              ]
            ~windows:[window ()] ~policy:(policy ()) ~now
        in
        Alcotest.(check (list string)) "порядок" ["DSK-1"] (refs plan) );
    ( "max_active_tasks ограничивает выбор",
      `Quick,
      fun () ->
        let policy = { (policy ()) with max_active_tasks = 1 } in
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~priority:P1 "DSK-1"; task ~priority:P0 "DSK-2"]
            ~windows:[window ()] ~policy ~now
        in
        Alcotest.(check (list string)) "выбрано" ["DSK-2"] (refs plan);
        (match plan.deferred_tasks with
        | [deferred] ->
            Alcotest.(check string) "причина" "max_active_tasks_reached" deferred.reason
        | _ -> Alcotest.fail "ожидалась одна отложенная задача") );
    ( "id плана уникален внутри секунды",
      `Quick,
      fun () ->
        let build () =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task "DSK-1"] ~windows:[window ()] ~policy:(policy ()) ~now
        in
        let first = build () in
        let second = build () in
        Alcotest.(check bool) "id различаются" true (not (String.equal first.id second.id)) );
  ]

let () = Alcotest.run "sova_domain" [ ( "план", tests ) ]
