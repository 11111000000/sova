(** Аутентификация через Doska: вход выполняет Mattermost, Sova доверяет
    только bearer-токену, который Doska выпустил после OAuth-обмена.

    Проверка — не проверка строки, а вызов Doska: просроченный и отозванный
    токен отвергается там же, где он был выпущен. *)

let ( let* ) promise callback = Lwt.bind promise callback

let respond ?(status = `Unauthorized) json =
  Dream.json ~status (Yojson.Safe.to_string json)

let base_url () =
  match Sys.getenv_opt "DOSKA_URL" with
  | Some value when String.trim value <> "" -> String.trim value
  | _ -> "http://127.0.0.1:8500"

let bearer_token request =
  match Dream.header request "authorization" with
  | Some header -> (
      match String.index_opt header ' ' with
      | Some space when space > 0 ->
          let scheme = String.lowercase_ascii (String.sub header 0 space) in
          let token =
            String.trim (String.sub header (space + 1) (String.length header - space - 1))
          in
          if scheme = "bearer" && token <> "" then Some token else None
      | _ -> None)
  | None -> None

let require_doska_user handler request =
  match bearer_token request with
  | None ->
      respond (`Assoc [ ("error", `String "вход через Mattermost не выполнен") ])
  | Some token -> (
      let* outcome =
        Sova_doska.Client.list_tasks ~base_url:(base_url ()) ~token
      in
      match outcome with
      | Ok _ -> handler request
      | Error _ ->
          respond
            (`Assoc
              [
                ( "error",
                  `String "токен Doska не принят: войдите через Mattermost заново" );
              ]))

let token request = bearer_token request
