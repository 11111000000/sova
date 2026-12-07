let valid_body =
  {| {"items":[{"id":"dsk-1","ref":"DSK-1","title":"Проверить адаптер","status":"todo","priority":"p1","due_at":null}]} |}

let invalid_body =
  {| {"items":[{"id":"dsk-2","ref":"DSK-2","title":"Плохой приоритет","status":"todo","priority":"urgent"}]} |}

let many_body =
  let items =
    List.init 100 (fun index ->
      Printf.sprintf
        {| {"id":"dsk-%d","ref":"DSK-%d","title":"Задача %d","status":"todo","priority":"p2","due_at":null} |}
        index index index)
  in
  Printf.sprintf {| {"items":[%s]} |} (String.concat "," items)

let iso_bodies =
  [
    ("2026-12-05T12:00:00Z", 1796472000.0);
    ("2026-12-05T15:00:00+03:00", 1796472000.0);
    ("2026-12-05", 1796428800.0);
    ("2026-12-05 12:00:00.500Z", 1796472000.0);
  ]

let iso_body value =
  Printf.sprintf
    {| {"items":[{"id":"dsk-3","ref":"DSK-3","title":"Дата","status":"todo","priority":"p2","due_at":"%s"}]} |}
    value

let invalid_date_body =
  {| {"items":[{"id":"dsk-4","ref":"DSK-4","title":"Плохая дата","status":"todo","priority":"p2","due_at":"not-a-date"}]} |}

let tasks_of result =
  match result with
  | Error error -> Alcotest.fail error
  | Ok page -> page.Sova_doska.Client.tasks

let tests =
  [
    ( "Doska items нормализуются в проекции",
      `Quick,
      fun () ->
        match Sova_doska.Client.parse_tasks valid_body with
        | Error error -> Alcotest.fail error
        | Ok page -> (
            Alcotest.(check bool) "усечения нет" false page.Sova_doska.Client.truncated;
            match page.Sova_doska.Client.tasks with
            | [task] ->
                Alcotest.(check string) "ref" "DSK-1" task.ref;
                Alcotest.(check string)
                  "priority"
                  "p1"
                  (Sova_domain.Types.priority_to_string task.priority)
            | _ -> Alcotest.fail "ожидалась одна задача") );
    ( "Неизвестный приоритет — ошибка границы, а не тихая заглушка",
      `Quick,
      fun () ->
        match Sova_doska.Client.parse_tasks invalid_body with
        | Error error -> Alcotest.(check bool) "причина про приоритет" true (String.length error > 0)
        | Ok _ -> Alcotest.fail "ожидалась ошибка нормализации" );
    ( "ISO-даты Doska превращаются в Unix-время",
      `Quick,
      fun () ->
        List.iter
          (fun (value, expected) ->
            match tasks_of (Sova_doska.Client.parse_tasks (iso_body value)) with
            | [task] ->
                Alcotest.(check bool)
                  value
                  true
                  (Float.equal expected (Option.value ~default:0.0 task.due_at))
            | _ -> Alcotest.fail (value ^ ": ожидалась одна задача"))
          iso_bodies );
    ( "Неразборчивая дата — ошибка границы, а не тихое отсутствие срока",
      `Quick,
      fun () ->
        match Sova_doska.Client.parse_tasks invalid_date_body with
        | Error error -> Alcotest.(check bool) "причина про дату" true (String.length error > 0)
        | Ok _ -> Alcotest.fail "ожидалась ошибка нормализации даты" );
    ( "достижение page_limit помечает усечение",
      `Quick,
      fun () ->
        match Sova_doska.Client.parse_tasks many_body with
        | Error error -> Alcotest.fail error
        | Ok page ->
            Alcotest.(check bool) "truncated" true page.Sova_doska.Client.truncated;
            Alcotest.(check int) "задачи получены" 100 (List.length page.Sova_doska.Client.tasks) );
  ]

let () = Alcotest.run "sova_doska" [ ("tasksource", tests) ]
