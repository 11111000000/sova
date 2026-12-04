open Sova_domain.Types

let ( let* ) result f = Result.bind result f

(* Doska отдаёт задачи по HTTP, но тяжёлый OCaml HTTP-клиент не нужен для
   первого TaskSource. Запрос уходит через curl; токен читается curl-конфигом
   из stdin, поэтому не попадает в argv и в логи процессов. *)
let read_all fd =
  let buffer = Buffer.create 4096 in
  let chunk = Bytes.create 4096 in
  let rec loop () =
    match Unix.read fd chunk 0 (Bytes.length chunk) with
    | 0 -> ()
    | n ->
        Buffer.add_subbytes buffer chunk 0 n;
        loop ()
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> loop ()
  in
  loop ();
  Buffer.contents buffer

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
  let in_r, in_w = Unix.pipe () in
  let out_r, out_w = Unix.pipe () in
  let err_r, err_w = Unix.pipe () in
  List.iter Unix.set_close_on_exec [ in_w; out_r; err_r ];
  let argv =
    [|
      "curl"; "--silent"; "--show-error"; "--fail-with-body"; "--max-time"; "30";
      "--config"; "-"; "--get"; "--data-urlencode"; "limit=100"; "--url"; url;
    |]
  in
  let env =
    [| "PATH=" ^ (match Sys.getenv_opt "PATH" with Some path -> path | None -> "/usr/bin:/bin") |]
  in
  let pid = Unix.create_process_env "curl" argv env in_r out_w err_w in
  Unix.close in_r;
  Unix.close out_w;
  Unix.close err_r;
  (try
     let config = Bytes.of_string (config_of token) in
     let length = Bytes.length config in
     let written = ref 0 in
     while !written < length do
       let n = Unix.write in_w config !written (length - !written) in
       written := !written + n
     done
   with Unix.Unix_error _ -> ());
  Unix.close in_w;
  let body = read_all out_r in
  let errors = read_all err_r in
  let status = snd (Unix.waitpid [] pid) in
  Unix.close out_r;
  Unix.close err_r;
  match status with
  | Unix.WEXITED 0 -> Ok body
  | Unix.WEXITED code -> Error (Printf.sprintf "curl завершился с кодом %d: %s" code (String.trim errors))
  | Unix.WSIGNALED signal -> Error (Printf.sprintf "curl убит сигналом %d" signal)
  | Unix.WSTOPPED signal -> Error (Printf.sprintf "curl остановлен сигналом %d" signal)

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
        (* Первый срез не парсит ISO-даты: Sova не должна изобретать точность.
           Срок будет подключён после общего Time-модуля и теста календаря. *)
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
  let* body = run ~url ~token in
  parse_tasks body
