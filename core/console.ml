(** How the command line prints. *)

type t = { is_json : bool; is_quiet : bool; is_compact : bool }

let of_args argv =
  let has flag = List.mem flag argv in
  { is_json = has "--json"; is_quiet = has "--quiet"; is_compact = has "--compact" }

let text console text = if not console.is_quiet then Host.out text
let print console value = if console.is_compact then Json.print value else Json.print_pretty value
let complain message = Host.err (message ^ "\n")

(** Reports a problem, also on standard output if that is to be JSON. *)
let failure console ~code message =
  complain message;
  if console.is_json then
    text console
      (Json.print
         (Json.record
            [
              ("ok", Json.boolean false);
              ("error", Json.record [ ("code", Json.text code); ("message", Json.text message) ]);
            ])
      ^ "\n")

(** Tells once which file is in use if nobody named one. *)
let notice argv db =
  let is_named =
    db <> None || match Host.env "GHOSTPAW_SOULS_DB" with Some path -> path <> "" | None -> false
  in
  if not (is_named || List.mem "--quiet" argv || Host.env "GHOSTPAW_QUIET" = Some "1") then
    complain ("using default db " ^ Opening.default_path ())
