(** Settings: what a call says comes first, then the environment, then the database. *)

type readiness = Converged | Legacy

let readiness = function
  | "converged" -> Converged
  | "legacy" -> Legacy
  | _ -> Fault.raise_ Validation "readiness must be converged|legacy"

let c_key = Db.col 0 "key"
let c_value = Db.col 1 "value"

let all db =
  Db.all db "SELECT key,value FROM souls_settings ORDER BY key" [] (fun row ->
      (Db.text row c_key, Db.text row c_value))

let get db key =
  Db.one db "SELECT value FROM souls_settings WHERE key=?" [ Db.of_text key ] (fun row ->
      Db.text row (Db.col 0 "value"))

let set db key value =
  (match (key, value) with
  | "strict", ("true" | "false") | "readiness", ("converged" | "legacy") -> ()
  | "readiness", _ -> Fault.raise_ Validation "Expected readiness converged|legacy."
  | _ -> Fault.raise_ Validation "Expected strict true|false.");
  Db.run db
    "INSERT INTO souls_settings (key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value"
    [ Db.of_text key; Db.of_text value ]

let strict_by_environment () =
  match Option.map Text.lowercase (Host.env "GHOSTPAW_SOULS_STRICT") with
  | Some ("1" | "true" | "yes") -> Some true
  | Some ("0" | "false" | "no") -> Some false
  | _ -> None

let resolve_strict db given =
  match if given = None then strict_by_environment () else given with
  | Some strict -> strict
  | None -> get db "strict" = Some "true"

(** Where {!resolve_strict} has it from when a call says nothing. *)
let strict_source db =
  if strict_by_environment () <> None then "env"
  else if get db "strict" <> None then "db"
  else "default"

let resolve_readiness db = function
  | Some name -> readiness name
  | None -> (
      match Host.env "GHOSTPAW_SOULS_READINESS" with
      | Some name -> readiness name
      | None -> Option.fold (get db "readiness") ~some:readiness ~none:Converged)
