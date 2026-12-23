(** Transactions for both kinds of [Db]. *)

(** Tries again when a signal handler interrupts it. *)
let rec insist tries run = try run () with _ when tries > 0 -> insist (tries - 1) run

(** All that [body] does or, after an exception, nothing. Nested ones are savepoints; [patiently]
    waits for the first lock. Natively, a signal handler may raise an exception between any two
    steps, even right after the transaction has begun: only SQLite knows then whether it has. *)
let transaction ~exec ~is_idle ~patiently ~depth ~set_depth body =
  let savepoint = "souls_" ^ string_of_int depth in
  let was_idle = depth = 0 && is_idle () and has_begun = ref false in
  let undo () =
    if depth > 0 then (
      exec ("ROLLBACK TO SAVEPOINT " ^ savepoint);
      exec ("RELEASE SAVEPOINT " ^ savepoint))
    else if not (is_idle ()) then exec "ROLLBACK"
  in
  match
    if depth > 0 then exec ("SAVEPOINT " ^ savepoint)
    else patiently (fun () -> exec "BEGIN IMMEDIATE");
    has_begun := true;
    set_depth (depth + 1);
    let result = body () in
    exec (if depth = 0 then "COMMIT" else "RELEASE SAVEPOINT " ^ savepoint);
    result
  with
  | result ->
      set_depth depth;
      result
  | exception error ->
      set_depth depth;
      (* If it never began, there may be a transaction of the caller's. *)
      if !has_begun || was_idle || depth > 0 then (try insist 100 undo with _ -> ());
      Fault.rethrow error
