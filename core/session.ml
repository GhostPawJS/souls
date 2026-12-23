(** The database of a long-lived server: opened by the first call, and kept. *)

type t = { path : string option; mutable opened : Opening.t option }

let make path = { path; opened = None }

let db session =
  match session.opened with
  | Some opened -> opened.db
  | None ->
      let opened = Opening.open_ (Opening.resolve session.path) in
      session.opened <- Some opened;
      opened.db

let close session =
  Option.iter Opening.close session.opened;
  session.opened <- None

(** Runs a tool by name; the flag tells whether its answer is an error. *)
let run db name input =
  let answer = (Option.get (Tools.find name)).run db input in
  (Tool.to_json answer, not answer.is_ok)

let call session name input = run (db session) name input
