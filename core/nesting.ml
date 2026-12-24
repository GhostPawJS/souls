(** Transactions for both kinds of [Db]. *)

(** A full disk, for one, makes SQLite end the whole transaction at once. Whoever goes on after that
    error would store the rest alone: outside of a transaction, a statement or savepoint is one by
    itself. *)
let refuse_rest () =
  Fault.other "The transaction was rolled back after an error; nothing more can be written in it."

(** Tries again when a signal handler interrupts it. What to raise in the end: the [error] that made
    it necessary, or else what the handler raised, as nobody may answer that in the caller's place. *)
let rec insist tries run error =
  match run () with
  | () -> error
  | exception next ->
      let error = if Fault.is_own next then error else next in
      if tries > 0 then insist (tries - 1) run error else error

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
  if depth > 0 && is_idle () then refuse_rest ();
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
      Fault.rethrow
        (if !has_begun || was_idle || depth > 0 then insist 100 undo error else error)
