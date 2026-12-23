(** Words as regular expressions see them: runs of ASCII letters, digits and underscores. *)

let split text =
  let size = Text.length text in
  let rec word from =
    if from = size then []
    else
      let stop = Credential.run text Credential.is_word from in
      if stop = from then word (from + 1) else Text.sub text from (stop - from) :: word stop
  in
  word 0

let words text = split (Text.lowercase text)

(** The two halves of "don't" are neighbours, with nothing but the apostrophe between them. *)
let has_dont text =
  let size = Text.length text in
  let is_edge at = at < 0 || at >= size || not (Credential.is_word (Text.code text at)) in
  Credential.after text "don't" (fun at stop -> is_edge (at - 1) && is_edge stop)

let is_negated text =
  let text = Text.lowercase_ascii text in
  List.exists
    (function "not" | "never" | "avoid" | "dont" | "refuse" | "without" -> true | _ -> false)
    (split text)
  || has_dont text

(** Runs of letters and digits of any script, and apostrophes, in lower case. *)
let letters text = Text.letter_runs (Text.lowercase text)
