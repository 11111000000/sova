let ( let* ) result f = Result.bind result f

let string_field json path =
  match Yojson.Safe.Util.member path json with
  | `String value -> Ok value
  | `Null -> Error (path ^ ": отсутствует строка")
  | _ -> Error (path ^ ": ожидалась строка")

let optional_float_field json path =
  match Yojson.Safe.Util.member path json with
  | `Null -> Ok None
  | `Float value -> Ok (Some value)
  | `Int value -> Ok (Some (float_of_int value))
  | _ -> Error (path ^ ": ожидалось число")

let float_field json path =
  let open Result in
  let* value = optional_float_field json path in
  match value with
  | Some value -> Ok value
  | None -> Error (path ^ ": отсутствует число")

let optional_string_field json path =
  match Yojson.Safe.Util.member path json with
  | `Null -> Ok None
  | `String value -> Ok (Some value)
  | _ -> Error (path ^ ": ожидалась строка")

let array_field json path ~default =
  match Yojson.Safe.Util.member path json with
  | `List items -> Ok items
  | `Null -> Ok default
  | _ -> Error (path ^ ": ожидался массив")

