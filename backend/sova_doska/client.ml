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

(* Потолок страницы Doska. Достижение потолка — не ошибка, а деградация:
   ответ обязан нести truncated, чтобы план не строился молча по неполной
   картине (принцип «молчаливое обрезание запрещено»). *)
let page_limit = 100

let run ~url ~token =
  let argv =
    [|
      "curl"; "--silent"; "--show-error"; "--fail-with-body"; "--max-time"; "30";
      "--config"; "-"; "--get"; "--data-urlencode";
      "limit=" ^ string_of_int page_limit; "--url"; url;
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

(* Doska отдаёт due_at строкой ISO-8601. Стандартная библиотека OCaml не
   разбирает UTC-даты, поэтому поддерживаем явное подмножество:
   YYYY-MM-DD[ T]HH:MM:SS[.frac][Z|+HH[:MM]|-HH[:MM]]. Дата без времени —
   полночь UTC; время без зоны — тоже UTC: зону источника мы не знаем, а
   молча применять зону сервера значило бы сдвигать дедлайны. Доли секунды
   отбрасываются: планирование работает целыми секундами. *)
let is_digit c = c >= '0' && c <= '9'

let parse_digits value offset count =
  let available = String.length value - offset in
  if count > available then None
  else
    let limit = offset + count in
    let rec loop index acc =
      if index = limit then Some acc
      else
        let c = value.[index] in
        if is_digit c then loop (index + 1) ((acc * 10) + (Char.code c - Char.code '0'))
        else None
    in
    loop offset 0

let leap_year year = (year mod 4 = 0 && year mod 100 <> 0) || year mod 400 = 0

let days_in_month year month =
  match month with
  | 1 | 3 | 5 | 7 | 8 | 10 | 12 -> 31
  | 4 | 6 | 9 | 11 -> 30
  | _ -> if leap_year year then 29 else 28

(* Гражданская дата → дни от 1970-01-01 (алгоритм Говарда Хиннанта). *)
let days_from_civil year month day =
  let year = if month <= 2 then year - 1 else year in
  let era = (if year >= 0 then year else year - 399) / 400 in
  let year_of_era = year - era * 400 in
  let day_of_year = (153 * (if month > 2 then month - 3 else month + 9) + 2) / 5 + day - 1 in
  let day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year in
  era * 146097 + day_of_era - 719468

let parse_zone_offset value start =
  let length = String.length value in
  let sign = match value.[start] with '+' -> 1 | '-' -> -1 | _ -> 0 in
  if sign = 0 then None
  else
    let ( let* ) = Option.bind in
    let zone_start = start + 1 in
    let zone_length = length - zone_start in
    let zone_minutes =
      if zone_length = 5 && value.[zone_start + 2] = ':' then
        let* hours = parse_digits value zone_start 2 in
        let* minutes = parse_digits value (zone_start + 3) 2 in
        Some (hours * 60 + minutes)
      else if zone_length = 4 then
        let* hours = parse_digits value zone_start 2 in
        let* minutes = parse_digits value (zone_start + 2) 2 in
        Some (hours * 60 + minutes)
      else None
    in
    match zone_minutes with
    | Some total when total < 24 * 60 -> Some (sign * total * 60)
    | _ -> None

let parse_iso8601 value =
  let length = String.length value in
  let ( let* ) = Option.bind in
  let char_at index = if index < length then Some value.[index] else None in
  let expect index c = match char_at index with Some x when x = c -> Some () | _ -> None in
  let* year = parse_digits value 0 4 in
  let* () = expect 4 '-' in
  let* month = parse_digits value 5 2 in
  let* () = expect 7 '-' in
  let* day = parse_digits value 8 2 in
  if month < 1 || month > 12 || day < 1 || day > days_in_month year month then None
  else
    let date_seconds = days_from_civil year month day * 86400 in
    if length = 10 then Some (float_of_int date_seconds)
    else
      let* () =
        match char_at 10 with Some ('T' | ' ') -> Some () | _ -> None
      in
      let* hour = parse_digits value 11 2 in
      let* () = expect 13 ':' in
      let* minute = parse_digits value 14 2 in
      let* () = expect 16 ':' in
      let* second = parse_digits value 17 2 in
      if hour > 23 || minute > 59 || second > 59 then None
      else
        let index = ref 19 in
        let fraction_ok =
          match char_at !index with
          | Some '.' ->
              incr index;
              let start = !index in
              let rec advance () =
                match char_at !index with
                | Some c when is_digit c ->
                    incr index;
                    advance ()
                | _ -> ()
              in
              advance ();
              !index > start
          | _ -> true
        in
        if not fraction_ok then None
        else
          let zone =
            if !index = length then Some 0
            else
              match value.[!index] with
              | 'Z' when !index + 1 = length -> Some 0
              | '+' | '-' -> parse_zone_offset value !index
              | _ -> None
          in
          let* zone = zone in
          Some (float_of_int (date_seconds + hour * 3600 + minute * 60 + second - zone))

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
    | `String value -> (
        match parse_iso8601 value with
        | Some seconds -> Ok (Some seconds)
        | None -> Error ("Doska-задача: поле due_at не ISO-8601: " ^ value))
    | `Float value -> Ok (Some value)
    | `Int value -> Ok (Some (float_of_int value))
    | _ -> Error "Doska-задача: поле due_at не дата"
  in
  let* token_p50 = optional_float json "token_p50" in
  let* token_p80 = optional_float json "token_p80" in
  let* agent_hours_p50 = optional_float json "agent_hours_p50" in
  let* agent_hours_p80 = optional_float json "agent_hours_p80" in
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
      agent_hours_p50;
      agent_hours_p80;
      assignee_id;
    }

type tasks_page = { tasks : task_projection list; truncated : bool }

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
      |> Result.map (fun tasks ->
             let truncated = List.length tasks >= page_limit in
             (* Держим не больше page_limit даже от сервера, который игнорирует
                limit: усечение возможно, и оно обязано быть видимым. *)
             let tasks =
               if truncated then
                 List.filteri (fun index _ -> index < page_limit) tasks
               else tasks
             in
             { tasks; truncated })
  | _ -> Error "Ответ Doska не содержит массив items"

let list_tasks ~base_url ~token =
  let url = Printf.sprintf "%s/api/v1/tasks/mine" (base_url_of base_url) in
  Lwt.bind (run ~url ~token) (fun outcome ->
      Lwt.return
        (match outcome with
         | Ok body -> parse_tasks body
         | Error error -> Error error))

(* Живость Doska — это «сервер отвечает», а не «токен принят»: диагностика
   должна работать именно тогда, когда вход сломан. HEAD-запрос к корню
   разбираем по кодам curl: 0 — ответ есть, 6 — DNS, 7 — соединение,
   28 — таймаут. Содержимое ответа нас не интересует. *)
type probe = { reachable : bool; detail : string }

let probe ~base_url =
  let timeout = 5.0 in
  let url = base_url_of base_url in
  let argv =
    [|
      "curl"; "--silent"; "--show-error"; "--head"; "--max-time";
      Printf.sprintf "%d" (int_of_float (Float.max timeout 1.0)); "--url"; url;
    |]
  in
  let env =
    [| "PATH=" ^ (match Sys.getenv_opt "PATH" with Some path -> path | None -> "/usr/bin:/bin") |]
  in
  let process = Lwt_process.open_process_none ~timeout ~env ("curl", argv) in
  let ( let* ) = Lwt.bind in
  let* status = process#status in
  Lwt.return
    (match status with
    | WEXITED 0 -> { reachable = true; detail = "ответ получен" }
    | WEXITED 6 -> { reachable = false; detail = "адрес не резолвится" }
    | WEXITED 7 -> { reachable = false; detail = "соединение не установлено" }
    | WEXITED 28 -> { reachable = false; detail = "таймаут" }
    | WEXITED code -> { reachable = false; detail = Printf.sprintf "curl exit %d" code }
    | WSIGNALED signal -> { reachable = false; detail = Printf.sprintf "curl signal %d" signal }
    | WSTOPPED signal -> { reachable = false; detail = Printf.sprintf "curl stopped by signal %d" signal })
