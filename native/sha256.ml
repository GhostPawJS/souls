(** SHA-256 of a text in UTF-8. *)

external digest : string -> string = "souls_sha256"

let hex text = digest (Unicode.well_formed text)
