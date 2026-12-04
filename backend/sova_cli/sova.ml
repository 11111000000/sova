open Cmdliner

let version () =
  print_endline (Printf.sprintf "%s %s" Sova_version.Version.name Sova_version.Version.version)

let version_cmd =
  Cmd.v
    (Cmd.info "version" ~doc:"Показать версию Sova")
    Term.(const version $ Term.const ())

let port =
  let doc = "Порт HTTP-сервера." in
  Arg.(value & opt int 8500 & info [ "port" ] ~docv:"PORT" ~doc)

let serve port =
  Printf.printf "Sova Planner: http://127.0.0.1:%d\n%!" port;
  Sova_api.Server.run port

let serve_cmd =
  Cmd.v
    (Cmd.info "serve" ~doc:"Запустить advisory-планировщик")
    Term.(const serve $ port)

let command = Cmd.group (Cmd.info "sova" ~doc:"Sova Planner") [ version_cmd; serve_cmd ]

let () = exit (Cmd.eval command)
