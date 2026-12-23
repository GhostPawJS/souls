(** The set of trigrams of a text: every three neighbouring UTF-16 units, sorted. *)

type t = int array

let of_units units count =
  let grams = Array.init (max 0 (count - 2)) (fun at -> (units.(at) lsl 32) lor (units.(at + 1) lsl 16) lor units.(at + 2)) in
  Array.sort (fun (a : int) b -> compare a b) grams;
  let used = ref 0 in
  Array.iter
    (fun gram ->
      if !used = 0 || grams.(!used - 1) <> gram then (
        grams.(!used) <- gram;
        incr used))
    grams;
  Array.sub grams 0 !used

(** In lower case, with single spaces, and two spaces around it. *)
let of_text text : t =
  let inner = Text.units (Text.collapse_spaces (Text.lowercase text)) in
  let size = Array.length inner in
  let units = Array.make (size + 4) 32 in
  Array.blit inner 0 units 2 size;
  of_units units (size + 4)
