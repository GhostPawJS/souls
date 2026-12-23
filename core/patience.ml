(** Waiting for other processes, for as long as whoever opened the connection asked for. *)

type t = {
  timeout : float;  (** milliseconds *)
  is_quiet : bool;  (** says nothing on standard error, which belongs to someone else in a library *)
}

let set exec milliseconds = exec ("PRAGMA busy_timeout=" ^ Num.to_string (Num.min milliseconds 2147483647.))

(* SQLite asks less and less often, up to ten times a second. Among steady writers, that can miss
   the free moment for the whole time, so here it only ever gets to ask a few times. *)
let glance = 15.

(** Does [act], again and again while another connection is in the way. *)
let run exec { timeout; is_quiet } act =
  let deadline = Clock.now () +. timeout in
  let rec attempt ~announced =
    match act () with
    | result -> result
    | exception error when Fault.is_busy error && Clock.now () < deadline ->
        if not announced then (
          if not is_quiet then
            Host.err ("Waiting for SQLite lock (timeout " ^ Num.to_string timeout ^ "ms).\n");
          set exec (Num.min glance timeout));
        Clock.pause ();
        attempt ~announced:true
  in
  match
    set exec 0.;
    attempt ~announced:false
  with
  | result ->
      set exec timeout;
      result
  | exception error ->
      set exec timeout;
      Fault.rethrow error
