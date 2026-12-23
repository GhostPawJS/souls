(** String operations used by the core. *)

type pattern

external length : string -> int = "length" [@@mel.get]
external code : string -> int -> int = "charCodeAt" [@@mel.send]
external slice : string -> int -> int -> string = "slice" [@@mel.send]
external trim : string -> string = "trim" [@@mel.send]
external lowercase : string -> string = "toLowerCase" [@@mel.send]
external uppercase : string -> string = "toUpperCase" [@@mel.send]
external starts_with : string -> string -> bool = "startsWith" [@@mel.send]
external ends_with : string -> string -> bool = "endsWith" [@@mel.send]
external contains : string -> string -> bool = "includes" [@@mel.send]
external index_of : string -> string -> int = "indexOf" [@@mel.send]
external index_after : string -> string -> int -> int = "indexOf" [@@mel.send]
external pad_end : string -> int -> string = "padEnd" [@@mel.send]
external repeat : string -> int -> string = "repeat" [@@mel.send]
external replace_literal : string -> string -> (unit -> string) -> string = "replaceAll" [@@mel.send]
external replace : string -> pattern -> string -> string = "replace" [@@mel.send]
external split : string -> pattern -> string array = "split" [@@mel.send]
external split_text : string -> string -> string array = "split" [@@mel.send]
external matches : pattern -> string -> bool = "test" [@@mel.send]
external well_formed : string -> string = "toWellFormed" [@@mel.send]

let concat separator = function
  | [] -> ""
  | first :: rest -> List.fold_left (fun text part -> text ^ separator ^ part) first rest

let sub text start length = slice text start (start + length)
let first count text = slice text 0 count
let find_from text from pattern = index_after text pattern from
let capitalize text = uppercase (first 1 text) ^ slice text 1 (length text)
let replace_all text pattern replacement = replace_literal text pattern (fun () -> replacement)
let is_blank text = trim text = ""
let index text pattern = match index_of text pattern with -1 -> None | at -> Some at
let digits : pattern = [%mel.raw "/^\\d+$/"]
let is_digits text = matches digits text
let spaces : pattern = [%mel.raw "/\\s+/g"]
let breaks : pattern = [%mel.raw "/\\r?\\n/"]

(** Without the rules for other scripts. *)
let lowercase_ascii : string -> string =
  [%mel.raw "text => text.replace(/[A-Z]+/g, letters => letters.toLowerCase())"]

let skip_spaces : string -> int -> int =
  [%mel.raw
    {|(text, at) => {
	while (at < text.length && text[at].trim() === '') at++;
	return at;
}|}]

(** The longest runs without white space. *)
let words text = match trim text with "" -> [] | inner -> Array.to_list (split inner spaces)

(** A single space for every run of white space. *)
let replace_spaces text = replace text spaces " "

(** The order of JavaScript, which compares UTF-16 code units. *)
let order : string -> string -> int = compare

(** Single spaces between words, and none around them. *)
let collapse_spaces text = trim (replace_spaces text)

let foreign : pattern = [%mel.raw "/[^\\p{L}\\p{N}']+/u"]

(** Longest runs of letters and digits of any script, and of apostrophes. *)
let letter_runs text = List.filter (fun run -> run <> "") (Array.to_list (split text foreign))

(** Splits at every occurrence of a separator. *)
let split_on separator text = Array.to_list (split_text text separator)

let lines text = Array.to_list (split text breaks)

(** The text as it reads back from the database: well formed and ending at the first NUL. *)
let stored text =
  let text = well_formed text in
  match index_of text "\000" with -1 -> text | at -> slice text 0 at

(** How long a text is for JavaScript: in UTF-16 code units. *)
let unit_count = length

let byte_length : string -> int = [%mel.raw "text => Buffer.byteLength(text)"]
