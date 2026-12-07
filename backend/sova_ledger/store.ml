let ( let* ) result f = Result.bind result f

let default_path () =
  match Sys.getenv_opt "SOVA_LEDGER_PATH" with
  | Some path when String.trim path <> "" -> String.trim path
  | _ ->
      let state_home =
        match Sys.getenv_opt "SOVA_STATE_HOME" with
        | Some path when String.trim path <> "" -> String.trim path
        | _ ->
            let home = match Sys.getenv_opt "HOME" with Some home -> home | None -> "." in
            Filename.concat home ".local/state"
      in
      Filename.concat (Filename.concat state_home "sova") "resource-ledger.json"

let read_all fd =
  let buffer = Buffer.create 8192 in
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

let rec ensure_directory path =
  if Sys.file_exists path then ()
  else begin
    ensure_directory (Filename.dirname path);
    Unix.mkdir path 0o700
  end

let load path =
  if not (Sys.file_exists path) then Ok Ledger.default
  else
    let* text =
      try
        let ic = open_in_bin path in
        let length = in_channel_length ic in
        let text = really_input_string ic length in
        close_in ic;
        Ok text
      with Sys_error error -> Error error
    in
    match Json.parse_ledger (Yojson.Safe.from_string text) with
    | Ok ledger -> (
        (* Миграция v1→v2 автоматическая: v1-окна не владели истиной о расходе,
           v2 выводит её из фактов. Файл новее Sova — явная ошибка, не попытка
           молча разобрать неизвестную схему. *)
        match Ledger.migrate ledger with
        | Ok migrated -> Ok migrated
        | Error error -> Error (Printf.sprintf "ledger %s: %s" path error))
    | Error error -> Error (Printf.sprintf "ledger %s: %s" path error)
    | exception Yojson.Json_error error ->
        Error (Printf.sprintf "ledger %s не разобран: %s" path error)

(* State живёт вне git (gap-анализ 2): перед каждой перезаписью ledger
   уходит в backups/, храним последние 10 копий — ручной бэкап не нужен. *)
let backups_dir path = Filename.concat (Filename.dirname path) "backups"

let is_backup_name basename entry =
  String.length entry > String.length basename + 5
  && String.starts_with ~prefix:(basename ^ ".") entry
  && String.ends_with ~suffix:".bak" entry

let prune_backups dir basename =
  let entries =
    Array.to_list (Sys.readdir dir)
    |> List.filter (is_backup_name basename)
    |> List.sort compare
  in
  let excess = List.length entries - 10 in
  if excess > 0 then
    List.iter
      (fun entry ->
        try Unix.unlink (Filename.concat dir entry) with Sys_error _ -> ())
      (List.filteri (fun index _ -> index < excess) entries)

let backup_existing path =
  if not (Sys.file_exists path) then Ok ()
  else
    try
      let dir = backups_dir path in
      ensure_directory dir;
      let stamp = Printf.sprintf "%.0f" (Unix.gettimeofday ()) in
      let dest =
        Filename.concat dir (Filename.basename path ^ "." ^ stamp ^ ".bak")
      in
      let ic = open_in_bin path in
      let length = in_channel_length ic in
      let content = really_input_string ic length in
      close_in ic;
      let oc = open_out_gen [ Open_wronly; Open_creat; Open_trunc ] 0o600 dest in
      output_string oc content;
      close_out oc;
      prune_backups dir (Filename.basename path);
      Ok ()
    with Sys_error error -> Error error

let save path ledger =
  let parent = Filename.dirname path in
  try
    ensure_directory parent;
    let* () = backup_existing path in
    let temporary = Printf.sprintf "%s.tmp.%d" path (Unix.getpid ()) in
    let fd = Unix.openfile temporary [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600 in
    let text = Yojson.Safe.to_string (Json.ledger_to_json ledger) in
    let outcome =
      try
        let bytes = Bytes.of_string text in
        let written = ref 0 in
        let length = Bytes.length bytes in
        while !written < length do
          let n = Unix.write fd bytes !written (length - !written) in
          written := !written + n
        done;
        Unix.close fd;
        Sys.rename temporary path;
        Ok ()
      with error ->
        (try Unix.close fd with _ -> ());
        (try Unix.unlink temporary with _ -> ());
        Error (Printexc.to_string error)
    in
    outcome
  with Unix.Unix_error (error, action, target) ->
    Error (Printf.sprintf "ledger write failed: %s %s: %s" action target (Unix.error_message error))

let with_lock path callback =
  let lock_path = path ^ ".lock" in
  let fd =
    Unix.openfile lock_path [ Unix.O_RDWR; Unix.O_CREAT ] 0o600
  in
  (try Unix.lockf fd Unix.F_LOCK 0 with error ->
     Unix.close fd;
     raise error);
  let outcome =
    try callback () with error -> Error (Printexc.to_string error)
  in
  (try Unix.lockf fd Unix.F_ULOCK 0 with _ -> ());
  Unix.close fd;
  outcome

let update path ~callback =
  with_lock path (fun () ->
      let* ledger = load path in
      let* (next, response) = callback ledger in
      let* () = save path next in
      Ok response)
