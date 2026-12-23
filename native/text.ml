(** String operations used by the core. Lengths and offsets are only ever applied to ASCII. *)

let length = String.length
let code text index = Char.code (String.unsafe_get text index)
let concat = String.concat
let sub = String.sub
let trim = Unicode.trim
let lowercase = Unicode.lowercase
let lowercase_ascii = String.lowercase_ascii
let letter_runs = Unicode.letter_runs
let capitalize = String.capitalize_ascii

let is_blank text = Unicode.space_end text 0 = String.length text
let starts_with text prefix = String.starts_with ~prefix text
let ends_with text suffix = String.ends_with ~suffix text
let pad_end text width = text ^ String.make (max 0 (width - String.length text)) ' '
let repeat text count = String.concat "" (List.init count (fun _ -> text))
let skip_spaces = Unicode.space_end
let byte_length text = String.length (Unicode.well_formed text)
let is_digits text = text <> "" && String.for_all (fun c -> c >= '0' && c <= '9') text

(** Byte offset of [pattern] at or after [from]. *)
let find_from text from pattern =
  let size = String.length pattern in
  let last = String.length text - size in
  let rec matches at k = k = size || (String.unsafe_get text (at + k) = String.unsafe_get pattern k && matches at (k + 1)) in
  let rec search at =
    if at > last then -1 else if matches at 0 then at else search (at + 1)
  in
  search from

let index text pattern = match find_from text 0 pattern with -1 -> None | at -> Some at
let contains text pattern = find_from text 0 pattern >= 0

let replace_all text pattern replacement =
  match find_from text 0 pattern with
  | -1 -> text
  | first ->
      let buffer = Buffer.create (String.length text + 16) in
      let rec go from at =
        Buffer.add_substring buffer text from (at - from);
        Buffer.add_string buffer replacement;
        let next = at + String.length pattern in
        match find_from text next pattern with
        | -1 -> Buffer.add_substring buffer text next (String.length text - next)
        | found -> go next found
      in
      go 0 first;
      Buffer.contents buffer

(** The order of JavaScript, which compares UTF-16 code units: characters beyond the first plane
    come before the last ones on it. *)
let order a b =
  let rank text at = if at < String.length text then Char.code text.[at] else -1 in
  let rec from at =
    let left = rank a at and right = rank b at in
    if left <> right then
      let place byte = if byte >= 0xf0 then 2 * 0xed + 1 else 2 * byte in
      if place left = place right then compare left right else compare (place left) (place right)
    else if left < 0 then 0
    else from (at + 1)
  in
  from 0

(** The longest runs without white space. *)
let words text =
  let size = String.length text in
  let rec word start at =
    if at >= size then [ String.sub text start (at - start) ]
    else
      let code, width = Unicode.decode text at in
      if Unicode.is_space code then String.sub text start (at - start) :: next at
      else word start (at + width)
  and next at =
    let start = Unicode.space_end text at in
    if start >= size then [] else word start start
  in
  next 0


(** Every run of white space becomes a single space. *)
let replace_spaces text =
  let inner = String.concat " " (words text) in
  if text = "" then ""
  else if inner = "" then " "
  else
    let last = String.length (Unicode.trim_end text) < String.length text in
    (if Unicode.space_end text 0 > 0 then " " else "") ^ inner ^ if last then " " else ""

(** Single spaces between words, and none around them. *)
let collapse_spaces text = String.concat " " (words text)

(** Splits at every occurrence of a separator. *)
let split_on separator text =
  let rec go from =
    match find_from text from separator with
    | -1 -> [ String.sub text from (String.length text - from) ]
    | at -> String.sub text from (at - from) :: go (at + String.length separator)
  in
  go 0

let lines text =
  List.map
    (fun line ->
      let size = String.length line in
      if size > 0 && line.[size - 1] = '\r' then String.sub line 0 (size - 1) else line)
    (String.split_on_char '\n' text)

(** The text as it reads back from the database: well formed and ending at the first NUL. *)
let stored text =
  let text = if String.contains text '\xed' then Unicode.well_formed text else text in
  match String.index_opt text '\000' with Some at -> String.sub text 0 at | None -> text

(** UTF-16 code units. *)
let units text =
  let split units code =
    if code < 0x10000 then code :: units
    else
      let rest = code - 0x10000 in
      (0xdc00 lor (rest land 0x3ff)) :: (0xd800 lor (rest lsr 10)) :: units
  in
  Array.of_list (List.rev (Unicode.fold split [] text))

(** How long a text is for JavaScript: in UTF-16 code units. *)
let unit_count text =
  let count = ref 0 in
  String.iter (fun c -> if c < '\x80' || c >= '\xc0' then incr count; if c >= '\xf0' then incr count) text;
  !count

(** The first [count] UTF-16 code units. *)
let first count text =
  if String.length text <= count then text
  else
    let buffer = Buffer.create (4 * count) in
    let rec go at used =
      if at < String.length text && used < count then
        let code, width = Unicode.decode text at in
        if code < 0x10000 then (
          Unicode.add buffer code;
          go (at + width) (used + 1))
        else if used + 2 <= count then (
          Unicode.add buffer code;
          go (at + width) (used + 2))
        else Unicode.add buffer (0xd800 lor ((code - 0x10000) lsr 10))
    in
    go 0 0;
    Buffer.contents buffer
