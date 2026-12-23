(** SHA-256 of a text in UTF-8. *)

let hex : string -> string =
  [%mel.raw
    "text => process.getBuiltinModule('node:crypto').createHash('sha256').update(text).digest('hex')"]
