open Sova_domain.Types

let now = 1764859200.0

let task ?(status = Todo) ?(priority = P2) ?(token_p80 = 2000.0) ?(agent_hours_p80 = None) ref =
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
    agent_hours_p50 = None;
    agent_hours_p80;
    assignee_id = None;
  }

let window ?(capacity = 10000.0) () =
  { id = "w1"; provider = "test"; kind = Manual; starts_at = now -. 3600.0; ends_at = now +. 3600.0; capacity_tokens = capacity }

let usage ?(window_id = Some "w1") ?(tokens = 400.0) () =
  {
    id = "u1";
    provider = "test";
    source = "doska";
    external_id = "dsk-1";
    window_id;
    started_at = now -. 600.0;
    ended_at = now -. 300.0;
    input_tokens = tokens;
    output_tokens = 0.0;
    result = "completed";
  }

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
            ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        Alcotest.(check (list string)) "порядок" [ "DSK-2"; "DSK-1" ] (refs plan) );
    ( "P2 не расходует защищённый резерв",
      `Quick,
      fun () ->
        let policy = policy ~protected:8000.0 () in
        let plan =
          Sova_domain.Plan.build_advisory_plan ~tasks:[task ~token_p80:3000.0 "DSK-1"]
            ~windows:[window ()] ~usage_events:[] ~policy ~now ~degraded:[]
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
            ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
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
            ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        Alcotest.(check (list string)) "порядок" ["DSK-1"] (refs plan) );
    ( "max_active_tasks ограничивает выбор",
      `Quick,
      fun () ->
        let policy = { (policy ()) with max_active_tasks = 1 } in
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~priority:P1 "DSK-1"; task ~priority:P0 "DSK-2"]
            ~windows:[window ()] ~usage_events:[] ~policy ~now ~degraded:[]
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
            ~tasks:[task "DSK-1"] ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        let first = build () in
        let second = build () in
        Alcotest.(check bool) "id различаются" true (not (String.equal first.id second.id)) );
    ( "остаток окна выводится из usage facts, а не из поля окна",
      `Quick,
      fun () ->
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~token_p80:2000.0 "DSK-1"]
            ~windows:[window ~capacity:3000.0 ()]
            ~usage_events:[usage ~tokens:1000.0 ()]
            ~policy:(policy ()) ~now ~degraded:[]
        in
        (* остаток 2000: задача p80=2000 входит ровно *)
        Alcotest.(check (list string)) "вошла" ["DSK-1"] (refs plan) );
    ( "бюджет плана — консервативная граница Σ p80",
      `Quick,
      fun () ->
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~token_p80:2000.0 "DSK-1"; task ~priority:P1 ~token_p80:3000.0 "DSK-2"]
            ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        Alcotest.(check bool) "kind" true
          (plan.bound_kind = Sova_domain.Types.Conservative_upper_bound);
        Alcotest.(check (float 1e-6)) "tokens_bound" 5000.0 plan.tokens_bound );
    ( "часы агента — отдельная валюта; без данных граница честно пустая",
      `Quick,
      fun () ->
        let with_hours =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~agent_hours_p80:(Some 1.5) "DSK-1"; task ~priority:P1 ~agent_hours_p80:(Some 2.0) "DSK-2"]
            ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        let without_hours =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~agent_hours_p80:(Some 1.5) "DSK-1"; task ~priority:P1 "DSK-2"]
            ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        (match with_hours.agent_hours_bound with
        | Some value -> Alcotest.(check (float 1e-6)) "сумма часов" 3.5 value
        | None -> Alcotest.fail "ожидалась сумма часов");
        Alcotest.(check bool) "без данных — None" true (Option.is_none without_hours.agent_hours_bound) );
    ( "спрос P0/P1 виден планировщику",
      `Quick,
      fun () ->
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~priority:P0 ~token_p80:4000.0 "DSK-1"; task ~priority:P1 ~token_p80:6000.0 "DSK-2"; task "DSK-3"]
            ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        Alcotest.(check (float 1e-6)) "demand" 10000.0 plan.protected_demand_p80 );
    ( "Default-оценка видна в reason codes, а не притворяется фактом",
      `Quick,
      fun () ->
        let with_default = task ~token_p80:0.0 "DSK-1" in
        (* token_p50 = Some 1000.0 в хелпере, поэтому честно соберём задачу без оценок *)
        let with_default = { with_default with token_p50 = None; token_p80 = None } in
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[with_default] ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        (match plan.selected_tasks with
        | [selected] ->
            Alcotest.(check bool)
              "estimate:default присутствует"
              true
              (List.exists (String.equal "estimate:default") selected.reason_codes)
        | _ -> Alcotest.fail "ожидалась одна задача");
        let from_source = { with_default with token_p50 = Some 500.0; token_p80 = Some 900.0 } in
        let plan2 =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[from_source] ~windows:[window ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        (match plan2.selected_tasks with
        | [selected] ->
            Alcotest.(check bool)
              "внешняя оценка молчит"
              false
              (List.exists (String.equal "estimate:default") selected.reason_codes)
        | _ -> Alcotest.fail "ожидалась одна задача") );
    ( "жадная раскладка: не поместившаяся P0 не блокирует меньшие задачи",
      `Quick,
      fun () ->
        let plan =
          Sova_domain.Plan.build_advisory_plan
            ~tasks:[task ~priority:P0 ~token_p80:9000.0 "DSK-1"; task ~priority:P1 ~token_p80:2000.0 "DSK-2"]
            ~windows:[window ~capacity:4000.0 ()] ~usage_events:[] ~policy:(policy ()) ~now ~degraded:[]
        in
        Alcotest.(check (list string)) "окно занято меньшей задачей" ["DSK-2"] (refs plan);
        (match List.find_opt (fun deferred -> String.equal deferred.planned.ref "DSK-1") plan.deferred_tasks with
        | Some deferred ->
            Alcotest.(check string) "причина" "not_enough_tokens_in_window" deferred.reason
        | None -> Alcotest.fail "ожидалась отложенная P0") );
  ]

let () = Alcotest.run "sova_domain" [ ( "план", tests ) ]
