(** Work that needs the network, as data: core code says what to request and how to go on, and
    [Http.run] of each platform does the waiting. *)

type request = {
  url : string;
  headers : (string * string) list;
  timeout : float;  (** milliseconds without any sign of the server *)
}

type response = {
  status : int;
  etag : string option;
  location : string option;  (** the complete address that a redirect leads to *)
  body : string;
}

type outcome = Answer of response | Timed_out | Failed of string

type 'a t =
  | Done of 'a
  | Fetch of request * (outcome -> 'a t)  (** the rest may raise, like any other code *)

let rec bind task next =
  match task with
  | Done value -> next value
  | Fetch (request, rest) -> Fetch (request, fun outcome -> bind (rest outcome) next)

let ( let* ) = bind

(** Runs [step] on each item in turn. *)
let rec each items step =
  match items with
  | [] -> Done []
  | item :: rest ->
      let* value = step item in
      let* values = each rest step in
      Done (value :: values)
