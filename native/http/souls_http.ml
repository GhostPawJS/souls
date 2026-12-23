(** Does the waiting for {!Souls_engine.Task}, through libcurl. *)

open Souls_engine

type answer = { status : int; etag : string option; location : string option; body : string }

external get : string -> string array -> float -> (answer option, string) result = "souls_http_get"

let fetch ({ url; headers; timeout } : Task.request) : Task.outcome =
  let line (name, value) = name ^ ": " ^ value in
  match get url (Array.of_list (List.map line headers)) timeout with
  | Error message -> Failed message
  | Ok None -> Timed_out
  | Ok (Some { status; etag; location; body }) ->
      Answer { status; etag; location; body = Unicode.well_formed body }

let rec run = function
  | Task.Done value -> value
  | Fetch (request, rest) -> run (rest (fetch request))
