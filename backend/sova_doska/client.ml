open Sova_domain.Types

let ( let* ) result f = Result.bind result f

(* Doska отдаёт задачи по HTTP, но тяжёлый OCaml HTTP-клиент не нужен для
   первого TaskSource. curl получает токен через stdin-конфиг, поэтому секрет
   не попадает в argv и в логи процессов. *)
let config_of token =
  let escape value =
    let buffer = Buffer.create (String.length value) in
    String.iter
      (fun c ->
        match c with
        | '"' -> Buffer.add_string buffer "\\\""
        | '\\' -> Buffer.add_string buffer "\\\\"
        | c -> Buffer.add_char buffer c)
      value;
    Buffer.contents buffer
  in
  Printf.sprintf "header = \"Authorization: Bearer %s\"\n" (escape token)

let run ~url ~token =
  let argv =
    [|
      "curl"; "--silent"; "--show-error"; "--fail-with-body"; "--max-time"; "30";
      "--config"; "-"; "--get"; "--data-urlencode"; "limit=100"; "--url"; url;
    |]
  in
  let env = [| "PATH=" ^ (match Sys.getenv_opt "PATH" with Some path -> path | None -> "/usr/bin:/bin") |] in
  Lwt.catch
    (fun () ->
      Lwt_process.pmap ~timeout:30.0 ~env ("curl", argv) (config_of token)
      |> Lwt.map (fun body -> Ok body))
    (fun error -> Lwt.return (Error (Printexc.to_string error)))

let base_url_of = function
  | "" -> "http://127.0.0.1:8500"
  | value -> String.trim value

let status_of_string = function
  | "todo" -> Ok Todo
  | "backlog" -> Ok Backlog
  | "in_progress" -> Ok In_progress
  | "blocked" -> Ok Blocked
  | "needs_input" -> Ok Needs_input
  | "in_review" -> Ok In_review
  | "done" -> Ok Done
  | "cancelled" -> Ok Cancelled
  | value -> Error ("Doska вернул неизвестный статус: " ^ value)

let priority_of_string = function
  | "p0" -> Ok P0
  | "p1" -> Ok P1
  | "p2" -> Ok P2
  | "p3" -> Ok P3
  | value -> Error ("Doska вернул неизвестный приоритет: " ^ value)

let required_string json name =
  match Yojson.Safe.Util.member name json with
  | `String value when String.trim value <> "" -> Ok (String.trim value)
  | _ -> Error ("Doska-задача без " ^ name)

let optional_float json name =
  match Yojson.Safe.Util.member name json with
  | `Float value -> Ok (Some value)
  | `Int value -> Ok (Some (float_of_int value))
  | `Null -> Ok None
  | _ -> Error ("Doska-задача: поле " ^ name ^ " не число")

let optional_string json name =
  match Yojson.Safe.Util.member name json with
  | `String value -> Ok (Some value)
  | `Null -> Ok None
  | _ -> Error ("Doska-задача: поле " ^ name ^ " не строка")

let parse_task json =
  let open Result in
  let* id = required_string json "id" in
  let* ref = required_string json "ref" in
  let* title = required_string json "title" in
  let* priority_value = required_string json "priority" in
  let* priority = priority_of_string priority_value in
  let status =
    match Yojson.Safe.Util.member "status" json with
    | `String value -> status_of_string value
    | _ -> Ok Backlog
  in
  let* status = status in
  let* due_at =
    match Yojson.Safe.Util.member "due_at" json with
    | `Null -> Ok None
    | `String value ->
        (* ISO-даты приходят в следующем срезе Time-модуля; сейчас нельзя
           изобретать точность календарного планирования. *)
        let _ = value in
        Ok None
    | `Float value -> Ok (Some value)
    | `Int value -> Ok (Some (float_of_int value))
    | _ -> Error "Doska-задача: поле due_at не дата"
  in
  let* token_p50 = optional_float json "token_p50" in
  let* token_p80 = optional_float json "token_p80" in
  let* assignee_id = optional_string json "assignee_id" in
  Ok
    {
      source = Doska;
      external_id = id;
      ref;
      title;
      status;
      priority;
      due_at;
      token_p50;
      token_p80;
      assignee_id;
    }

let parse_tasks body =
  let open Result in
  let* json =
    match Yojson.Safe.from_string body with
    | json -> Ok json
    | exception Yojson.Json_error error -> Error ("Ответ Doska не разобран: " ^ error)
  in
  match Yojson.Safe.Util.member "items" json with
  | `List items ->
      List.fold_left
        (fun outcome item ->
          match (outcome, parse_task item) with
          | Ok values, Ok value -> Ok (value :: values)
          | Error error, _ -> Error error
          | _, Error error -> Error error)
        (Ok []) items
      |> Result.map List.rev
  | _ -> Error "Ответ Doska не содержит массив items"

let list_tasks ~base_url ~token =
  let url = Printf.sprintf "%s/api/v1/tasks/mine" (base_url_of base_url) in
  Lwt.bind (run ~url ~token) (fun outcome ->
      Lwt.return
        (match outcome with
         | Ok body -> parse_tasks body
         | Error error -> Error error))
