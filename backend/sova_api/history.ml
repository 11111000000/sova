(* Append-only история advisory-планов: один план — одна строка JSONL.
   Файл только растёт; переписывать прошлое запрещено принципом наблюдаемости.
   Хранилище на границе API, потому что JSON плана кодируется здесь же. *)

let default_path () =
  match Sys.getenv_opt "SOVA_PLAN_HISTORY_PATH" with
  | Some path when String.trim path <> "" -> String.trim path
  | _ ->
      Filename.concat
        (Filename.dirname (Sova_ledger.Store.default_path ()))
        "plan-history.jsonl"

let ensure_directory path =
  if Sys.file_exists path then ()
  else begin
    let rec loop dir =
      if not (Sys.file_exists dir) then begin
        loop (Filename.dirname dir);
        Unix.mkdir dir 0o700
      end
    in
    loop path
  end

let append path plan_json =
  try
    ensure_directory (Filename.dirname path);
    let oc = open_out_gen [ Open_wronly; Open_append; Open_creat ] 0o600 path in
    output_string oc (Yojson.Safe.to_string plan_json ^ "\n");
    close_out oc;
    Ok ()
  with
  | Sys_error error -> Error error
  | Unix.Unix_error (error, action, target) ->
      (* EACCES на state-каталоге не должен ронять advisory-план с 500:
         журнал — best effort, отказ уходит в Error и журнал сервера. *)
      Error (Printf.sprintf "%s %s: %s" action target (Unix.error_message error))

let read path =
  if not (Sys.file_exists path) then Ok []
  else
    try
      let ic = open_in_bin path in
      let lines = ref [] in
      (try
         while true do
           lines := input_line ic :: !lines
         done
       with End_of_file -> ());
      close_in ic;
      Ok (List.rev !lines)
    with Sys_error error -> Error error

let respond ?(status = `OK) json =
  Dream.json ~status (Yojson.Safe.to_string json)

let error_json message =
  `Assoc [ ("status", `String "error"); ("error", `String message) ]

(* Битая строка не блокирует наблюдение, но и не прячется: считаем её отдельно. *)
let list_handler request =
  let limit =
    match Dream.query request "limit" with
    | Some value -> (
        match int_of_string_opt value with
        | Some number when number > 0 -> min number 200
        | _ -> 50)
    | None -> 50
  in
  let path = default_path () in
  match read path with
  | Error message -> respond ~status:`Internal_Server_Error (error_json message)
  | Ok lines ->
      let total = List.length lines in
      let newest_first = List.rev lines in
      let taken, skipped =
        newest_first
        |> List.filteri (fun index _ -> index < limit)
        |> List.fold_left
          (fun (items, bad) line ->
            if String.trim line = "" then (items, bad + 1)
            else (
              match Yojson.Safe.from_string line with
              | json -> (json :: items, bad)
              | exception _ -> (items, bad + 1)))
          ([], 0)
      in
      respond
        (`Assoc
          [
            ("count", `Int (List.length taken));
            ("total", `Int total);
            ("truncated", `Bool (total > limit));
            ("skipped", `Int skipped);
            ("items", `List (List.rev taken));
          ])

(* Приятие плана — отдельный append-only факт в собственном файле: строки
   acceptance не смешиваются с версиями планов, чтобы история решений
   оставалась чистой. Principal пока не известен (нет Doska /me) — файл
   solo-режима, это зафиксировано в ADR 0007. *)
let acceptances_path () =
  match Sys.getenv_opt "SOVA_PLAN_ACCEPTANCES_PATH" with
  | Some path when String.trim path <> "" -> String.trim path
  | _ ->
      Filename.concat
        (Filename.dirname (default_path ()))
        "plan-acceptances.jsonl"

let accept_handler request =
  let ( let* ) promise callback = Lwt.bind promise callback in
  let* body = Dream.body request in
  match Yojson.Safe.from_string body with
  | exception Yojson.Json_error message ->
      respond ~status:`Bad_Request (error_json ("тело не разобрано: " ^ message))
  | json -> (
      match Yojson.Safe.Util.member "plan_id" json with
      | `String plan_id when String.trim plan_id <> "" ->
          let record =
            `Assoc
              [
                ("type", `String "acceptance");
                ("plan_id", `String plan_id);
                ("accepted_at", `Float (Unix.gettimeofday ()));
              ]
          in
          (match append (acceptances_path ()) record with
          | Ok () -> respond record
          | Error message ->
              respond ~status:`Internal_Server_Error (error_json message))
      | _ ->
          respond ~status:`Bad_Request (error_json "plan_id: ожидалась непустая строка"))

(* Список приятий: новейшие первыми, битые строки считаются, не прячутся. *)
let list_acceptances_handler request =
  let limit =
    match Dream.query request "limit" with
    | Some value -> (
        match int_of_string_opt value with
        | Some number when number > 0 -> min number 200
        | _ -> 50)
    | None -> 50
  in
  let path = acceptances_path () in
  match read path with
  | Error message -> respond ~status:`Internal_Server_Error (error_json message)
  | Ok lines -> (
      let total = List.length lines in
      let parsed, skipped =
        List.rev lines
        |> List.fold_left
          (fun (items, bad) line ->
            if String.trim line = "" then (items, bad + 1)
            else (
              match Yojson.Safe.from_string line with
              | json -> (json :: items, bad)
              | exception _ -> (items, bad + 1)))
          ([], 0)
      in
      let taken = List.filteri (fun index _ -> index < limit) parsed in
      respond
        (`Assoc
          [
            ("count", `Int (List.length taken));
            ("total", `Int (List.length parsed));
            ("truncated", `Bool (total > List.length parsed));
            ("skipped", `Int skipped);
            ("items", `List taken);
          ]))
