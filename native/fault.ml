(** Domain errors. *)

type code =
  | Conflict
  | Not_found
  | State
  | Validation
  | Ether
  | Ether_fetch
  | Ether_not_found
  | Ether_parse
  | Usage  (** what the user of a command line got wrong *)

exception Souls of code * string
exception Other of string
exception Storage of int * string  (** SQLite: extended result code and message *)

let raise_ code message = raise (Souls (code, message))
let other message = raise (Other message)
let range = other
let rethrow = raise

let () =
  Callback.register_exception "souls.other" (Other "");
  Callback.register_exception "souls.storage" (Storage (0, ""))

let code = function Souls (code, _) -> Some code | _ -> None

(* The low byte is the primary code: 1 a refused statement, 5 busy, 6 locked, 19 a constraint. *)
let storage = function Storage (code, _) -> code land 255 | _ -> 0
let is_busy error = match storage error with 5 | 6 -> true | _ -> false

(** Whether the engine or OCaml raised it. Anything else comes from a signal handler of the program
    around the library, a timeout for instance, and is not the engine's to answer. The
    name alone would not tell: exceptions defined in a function have none of a module. *)
let is_own = function
  | Failure _ | Not_found | Invalid_argument _ | Sys_error _ | End_of_file | Division_by_zero | Match_failure _
  | Assert_failure _ | Stack_overflow | Out_of_memory | Sys_blocked_io | Undefined_recursive_module _ ->
      true
  | error -> String.starts_with ~prefix:"Souls_engine" (Printexc.exn_slot_name error)

let class_name = function
  | Conflict -> "SoulsConflictError"
  | Not_found -> "SoulsNotFoundError"
  | State -> "SoulsStateError"
  | Validation -> "SoulsValidationError"
  | Ether -> "EtherError"
  | Ether_fetch -> "EtherFetchError"
  | Ether_not_found -> "EtherNotFoundError"
  | Ether_parse -> "EtherParseError"
  | Usage -> "Error"

let message = function
  | Souls (_, message) | Other message | Storage (_, message) | Sys_error message -> message
  | Stack_overflow -> "Maximum call stack size exceeded"
  | error -> Printexc.to_string error

(** The error as shown for unexpected failures: class name and message. *)
let describe error =
  (match error with Souls (code, _) -> class_name code | Other "Invalid time value" -> "RangeError" | _ -> "Error") ^ ": " ^ message error

let () =
  Printexc.register_printer (function
    | (Souls _ | Other _ | Storage _) as error -> Some (describe error)
    | _ -> None)
