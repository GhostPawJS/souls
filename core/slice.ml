(** Result limits: like SQL and JavaScript callers expect, a negative limit counts from the end. *)

let[@tail_mod_cons] rec take n = function x :: rest when n > 0 -> x :: take (n - 1) rest | _ -> []

(** A limit as [Array.slice] understands it: whole, and nothing for something that is no number.
    Lists are far shorter than the bound, which keeps later sums in range. *)
let whole limit =
  let bound = 1_073_741_824. in
  if limit <> limit then 0 else int_of_float (Num.max (-.bound) (Num.min bound limit))

let first limit list = if limit >= 0 then take limit list else take (List.length list + limit) list

(** What a stable sort followed by {!first} gives, without sorting everything for the sake of a few. *)
let best limit compare list =
  let rec insert room item = function
    | _ when room = 0 -> []
    | kept :: rest when compare kept item <= 0 -> kept :: insert (room - 1) item rest
    | rest -> item :: take (room - 1) rest
  in
  if limit < 0 || limit > 32 then first limit (List.stable_sort compare list)
  else List.fold_left (fun kept item -> insert limit item kept) [] list

(** The part of a list that a page shows. *)
let window ~offset ~limit list =
  let rec skip n = function _ :: rest when n > 0 -> skip (n - 1) rest | rest -> rest in
  take (whole limit) (skip (whole offset) list)

(** The order of [(a, b) => b - a]. *)
let descending (a : float) (b : float) = if a > b then -1 else if a < b then 1 else 0

(** Like [List.concat_map], whose JavaScript overflows the stack on long lists. *)
let concat_map make list =
  List.rev (List.fold_left (fun result item -> List.rev_append (make item) result) [] list)

(** Every item once, where it came first. *)
let distinct list =
  let known = Tbl.create () in
  List.iter (fun item -> Tbl.set known item ()) list;
  Tbl.keys known
