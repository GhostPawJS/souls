(** Waiting for other processes, for as long as whoever opened the connection asked for. *)

let set exec milliseconds = exec ("PRAGMA busy_timeout=" ^ Num.to_string (Num.min milliseconds 2147483647.))

(* SQLite asks less and less often, up to ten times a second. Among steady writers, that can miss
   the free moment for the whole time, so here it only ever gets to ask a few times. *)
let glance = 15.

(** Executes [sql], again and again while another connection is in the way. *)
let run exec ~timeout sql =
  let deadline = Clock.now () +. timeout in
  let rec attempt ~announced =
    match exec sql with
    | () -> set exec timeout
    | exception error when Fault.is_busy error && Clock.now () < deadline ->
        if not announced then
          Host.err ("Waiting for SQLite lock (timeout " ^ Num.to_string timeout ^ "ms).\n");
        Clock.pause ();
        attempt ~announced:true
    | exception error ->
        set exec timeout;
        Fault.rethrow error
  in
  set exec (Num.min glance timeout);
  attempt ~announced:false
