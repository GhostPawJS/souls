(** Domain errors: the exported JavaScript classes, so [instanceof] works for callers. *)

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

[%%mel.raw
{|
class SoulsError extends Error {
	static name = 'SoulsError'; // which minifying would change
	name = 'SoulsError';
}
class SoulsNotFoundError extends SoulsError {
	static name = 'SoulsNotFoundError';
	name = 'SoulsNotFoundError';
}
class SoulsValidationError extends SoulsError {
	static name = 'SoulsValidationError';
	name = 'SoulsValidationError';
}
class SoulsStateError extends SoulsError {
	static name = 'SoulsStateError';
	name = 'SoulsStateError';
}
class SoulsConflictError extends SoulsStateError {
	static name = 'SoulsConflictError';
	name = 'SoulsConflictError';
}
class EtherError extends SoulsError {
	static name = 'EtherError';
	name = 'EtherError';
}
class EtherFetchError extends EtherError {
	static name = 'EtherFetchError';
	name = 'EtherFetchError';
}
class EtherParseError extends EtherError {
	static name = 'EtherParseError';
	name = 'EtherParseError';
}
class EtherNotFoundError extends EtherError {
	static name = 'EtherNotFoundError';
	name = 'EtherNotFoundError';
}
class CliUsageError extends Error {
	exitCode = 2;
}
|}]

type constructor

let souls_error : constructor = [%mel.raw "SoulsError"]
let not_found_error : constructor = [%mel.raw "SoulsNotFoundError"]
let validation_error : constructor = [%mel.raw "SoulsValidationError"]
let state_error : constructor = [%mel.raw "SoulsStateError"]
let conflict_error : constructor = [%mel.raw "SoulsConflictError"]
let ether_error : constructor = [%mel.raw "EtherError"]
let ether_fetch_error : constructor = [%mel.raw "EtherFetchError"]
let ether_parse_error : constructor = [%mel.raw "EtherParseError"]
let ether_not_found_error : constructor = [%mel.raw "EtherNotFoundError"]
let usage_error : constructor = [%mel.raw "CliUsageError"]
let is_souls_error : 'a. 'a -> bool = [%mel.raw "value => value instanceof SoulsError"]
let is_ether_error : 'a. 'a -> bool = [%mel.raw "value => value instanceof EtherError"]
let throw_new : constructor -> string -> 'a = [%mel.raw "(type, message) => { throw new type(message); }"]
let throw : 'a -> 'b = [%mel.raw "error => { throw error; }"]
let generic : constructor = [%mel.raw "Error"]
let range_error : constructor = [%mel.raw "RangeError"]

let raise_ code message =
  throw_new
    (match code with
    | Conflict -> conflict_error
    | Not_found -> not_found_error
    | State -> state_error
    | Validation -> validation_error
    | Ether -> ether_error
    | Ether_fetch -> ether_fetch_error
    | Ether_not_found -> ether_not_found_error
    | Ether_parse -> ether_parse_error
    | Usage -> usage_error)
    message

let other message = throw_new generic message
let range message = throw_new range_error message

(** Raises a caught error again as the very same JavaScript value.

    What no case of a [match] or [try] handles is raised again too, but wrapped in an OCaml
    exception. Where callers of the npm package can see it, the last case has to be this one. *)
let rethrow = function Js.Exn.Error error -> throw error | error -> raise error

external display : 'a -> string = "String"

let name_of : Js.Exn.t -> string =
  [%mel.raw
    "error => (error instanceof SoulsError ? error.name : error instanceof CliUsageError ? 'CliUsageError' : '')"]

let code = function
  | Js.Exn.Error error -> (
      match name_of error with
      | "SoulsConflictError" -> Some Conflict
      | "SoulsNotFoundError" -> Some Not_found
      | "SoulsStateError" -> Some State
      | "SoulsValidationError" -> Some Validation
      | "EtherFetchError" -> Some Ether_fetch
      | "EtherNotFoundError" -> Some Ether_not_found
      | "EtherParseError" -> Some Ether_parse
      | "CliUsageError" -> Some Usage
      | "" -> None
      | _ -> Some Ether)
  | _ -> None

(* The low byte is the primary code: 1 a refused statement, 5 busy, 6 locked, 19 a constraint. *)
let storage_of : Js.Exn.t -> int = [%mel.raw "error => error?.errcode & 255"]
let storage = function Js.Exn.Error error -> storage_of error | _ -> 0

(** Always, as nothing can interrupt JavaScript. *)
let is_own _ = true

let is_busy error = match storage error with 5 | 6 -> true | _ -> false

let message_of : Js.Exn.t -> string =
  [%mel.raw "error => (error instanceof Error ? error.message : String(error))"]

let message = function Js.Exn.Error error -> message_of error | error -> display error
let describe = function Js.Exn.Error error -> display error | error -> display error
