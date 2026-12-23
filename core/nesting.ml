(** Transactions for both kinds of [Db]. *)

(** All that [body] does or, after an exception, nothing. Nested ones are savepoints; [patiently]
    waits for the first lock. *)
let transaction ~exec ~patiently ~depth ~set_depth body =
  let savepoint = "souls_" ^ string_of_int depth in
  if depth > 0 then exec ("SAVEPOINT " ^ savepoint)
  else patiently (fun () -> exec "BEGIN IMMEDIATE");
  set_depth (depth + 1);
  match
    let result = body () in
    exec (if depth = 0 then "COMMIT" else "RELEASE SAVEPOINT " ^ savepoint);
    result
  with
  | result ->
      set_depth depth;
      result
  | exception error ->
      (try
         if depth = 0 then exec "ROLLBACK"
         else (
           exec ("ROLLBACK TO SAVEPOINT " ^ savepoint);
           exec ("RELEASE SAVEPOINT " ^ savepoint))
       with _ -> ());
      set_depth depth;
      Fault.rethrow error
