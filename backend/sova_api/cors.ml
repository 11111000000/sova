(* CORS нужен только для отдельного static-сервера в разработке.
   Продуктовый путь — тот же origin: Dream раздаёт apps/web. Разрешённые
   origin'ы держим в одном месте, чтобы preflight и обычные ответы не
   расходились. *)
let allowed_origin = function
  | Some ("http://localhost:8610" | "http://127.0.0.1:8610") -> true
  | Some "https://sova.sibres.tech" -> true
  | _ -> false

let add_cors response request =
  match Dream.header request "origin" with
  | Some origin when allowed_origin (Some origin) ->
      let () = Dream.add_header response "Access-Control-Allow-Origin" origin in
      let () = Dream.add_header response "Vary" "Origin" in
      response
  | _ -> response

(* Origin и Vary добавляет общий add_cors в handler — здесь только
   preflight-специфика, иначе заголовок задваивается и браузер его отклоняет. *)
let preflight request =
  let ( let* ) = Lwt.bind in
  let* response = Dream.empty `No_Content in
  let () =
    match Dream.header request "origin" with
      | Some origin when allowed_origin (Some origin) ->
        Dream.add_header response "Access-Control-Allow-Methods" "GET, POST, OPTIONS";
        Dream.add_header response "Access-Control-Allow-Headers" "authorization, content-type"
    | _ -> ()
  in
  Lwt.return response
