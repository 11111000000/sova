let valid_body =
  {| {"items":[{"id":"dsk-1","ref":"DSK-1","title":"Проверить адаптер","status":"todo","priority":"p1","due_at":null}]} |}

let invalid_body =
  {| {"items":[{"id":"dsk-2","ref":"DSK-2","title":"Плохой приоритет","status":"todo","priority":"urgent"}]} |}

let tests =
  [
    ( "Doska items нормализуются в проекции",
      `Quick,
      fun () ->
        match Sova_doska.Client.parse_tasks valid_body with
        | Error error -> Alcotest.fail error
        | Ok [task] ->
            Alcotest.(check string) "ref" "DSK-1" task.ref;
            Alcotest.(check string) "priority" "p1" (Sova_domain.Types.priority_to_string task.priority)
        | Ok _ -> Alcotest.fail "ожидалась одна задача" );
    ( "Неизвестный приоритет — ошибка границы, а не тихая заглушка",
      `Quick,
      fun () ->
        match Sova_doska.Client.parse_tasks invalid_body with
        | Error error -> Alcotest.(check bool) "причина про приоритет" true (String.length error > 0)
        | Ok _ -> Alcotest.fail "ожидалась ошибка нормализации" );
  ]

let () = Alcotest.run "sova_doska" [ ( "tasksource", tests ) ]
