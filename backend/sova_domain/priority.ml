open Types

let weight = function P0 -> 400.0 | P1 -> 300.0 | P2 -> 200.0 | P3 -> 100.0

let score_task ~now (task : task_projection) =
  let reasons = [] in
  let score = weight task.priority in
  let score, reasons =
    match task.due_at with
    | None -> (score, "no_deadline" :: reasons)
    | Some due when due < now -> (score +. 300.0, "overdue" :: reasons)
    | Some due ->
        let hours_left = (due -. now) /. 3600.0 in
        if hours_left <= 24.0 then (score +. 200.0, "deadline_within_24h" :: reasons)
        else if hours_left <= 7.0 *. 24.0 then
          (score +. 100.0, "deadline_within_week" :: reasons)
        else (score, reasons)
  in
  let reasons =
    match task.priority with P0 -> "priority_p0" :: reasons | P1 -> "priority_p1" :: reasons | _ -> reasons
  in
  (score, reasons)
