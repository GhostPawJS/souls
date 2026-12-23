(** Whole milliseconds since the epoch. *)
external now : unit -> (float[@unboxed]) = "souls_no_bytecode" "souls_now" [@@noalloc]

(** Sleeps for a millisecond. *)
external pause : unit -> unit = "souls_pause"
