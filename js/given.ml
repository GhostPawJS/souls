(** Optional arguments as JavaScript callers pass them: absent, [undefined] or [null]. *)

(** [value ?? fallback] for a default parameter, which only [undefined] triggers. *)
let default fallback value = if Json.is_undefined value then fallback else value

(** Refuses [null] for options, which only [undefined] leaves out. *)
let options value =
  if Json.is_null value then Fault.raise_ Validation "options must be an object" else value

(** Refuses an input that is missing altogether. *)
let input value =
  if Json.is_container value then value else Fault.raise_ Validation "input must be an object"

(** What JavaScript callers get when there is nothing. *)
let found encode = function Some value -> encode value | None -> Json.undefined

(** Warnings that callers can read, but that neither [JSON] nor a spread copies. *)
let warn : Json.t -> Json.t -> Json.t =
  [%mel.raw
    "(record, warnings) => Object.defineProperty(record, 'warnings', { value: warnings, enumerable: false })"]

let with_hidden_warnings encode (value, warnings) =
  let record = encode value in
  if List.is_empty warnings then record else warn record (Codec.texts warnings)
