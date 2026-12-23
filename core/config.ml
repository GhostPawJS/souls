(** Settings: what a call says comes first, then the environment, then the database. *)

type readiness = Converged | Legacy

let readiness_name = function Converged -> "converged" | Legacy -> "legacy"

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

let resolve_strict db = function
  | Some strict -> strict
  | None -> (
      match Option.map Text.lowercase (Host.env "GHOSTPAW_SOULS_STRICT") with
      | Some ("1" | "true" | "yes") -> true
      | Some ("0" | "false" | "no") -> false
      | _ -> get db "strict" = Some "true")

let resolve_readiness db = function
  | Some known -> known
  | None -> (
      match Host.env "GHOSTPAW_SOULS_READINESS" with
      | Some value -> readiness value
      | None -> Option.fold (get db "readiness") ~some:readiness ~none:Converged)
