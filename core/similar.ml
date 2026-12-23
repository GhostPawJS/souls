(** Likeness of wording: the share of trigrams two texts have in common. *)

(** How many trigrams two sets share. *)
let shared (a : Grams.t) (b : Grams.t) =
  let size_a = Array.length a and size_b = Array.length b in
  let rec count at_a at_b found =
    if at_a = size_a || at_b = size_b then found
    else
      let gram_a : int = Array.unsafe_get a at_a and gram_b : int = Array.unsafe_get b at_b in
      if gram_a = gram_b then count (at_a + 1) (at_b + 1) (found + 1)
      else if gram_a < gram_b then count (at_a + 1) at_b found
      else count at_a (at_b + 1) found
  in
  count 0 0 0

(** From 0 to 1, as Jaccard has it. *)
let grams a b =
  let common = shared a b in
  float_of_int common /. float_of_int (Array.length a + Array.length b - common)

let texts a b = grams (Grams.of_text a) (Grams.of_text b)

(* {1 Clusters} *)

(** The trigrams that a text alike must share at least one of. Being alike to the degree of
    [threshold] takes that share of all trigrams in common, so all but so many may be missing; the
    rarest are the quickest to look up. *)
let probes grams threshold frequency =
  let size = Array.length grams in
  let needed = int_of_float (ceil (threshold *. float_of_int size *. (1. -. 1e-9))) in
  let chosen = Array.copy grams in
  Array.stable_sort (fun a b -> compare (frequency a : int) (frequency b)) chosen;
  Array.sub chosen 0 (max 0 (min size (size - needed + 1)))

(** Groups texts that are connected by likeness of at least [threshold], directly or through others,
    or by [linked], which tells the indexes that belong to one anyway.

    Gives the members of each group by index. Groups come in the order of their first members; a
    group grows by the lowest index that is connected to it, which decides the order inside. *)
let clusters ?(linked = fun _ -> []) texts ~threshold =
  let count = Array.length texts in
  let sets = Array.map Grams.of_text texts in
  let taken = Array.make count false in
  let holders : (int, int Column.t) Tbl.t = Tbl.create () in
  let holding gram =
    match Tbl.find holders gram with
    | Some column -> column
    | None ->
        let column = Column.create () in
        Tbl.set holders gram column;
        column
  in
  let frequency gram = Column.length (holding gram) in
  let is_indexed = threshold > 0. && count > 1 in
  if is_indexed then
    Array.iteri (fun index set -> Array.iter (fun gram -> Column.add (holding gram) index) set) sets;
  let is_alike a b = grams sets.(a) sets.(b) >= threshold in
  (* The last one that looked at an index, so none is compared twice for the same member. *)
  let seen = Array.make count (-1) in
  let find_alike member take =
    if is_indexed then
      Array.iter
        (fun gram ->
          let column = holding gram in
          let kept = ref 0 in
          (* What is taken leaves the column, or many equal texts would be passed over again and again. *)
          for at = 0 to Column.length column - 1 do
            let other = Column.get column at in
            if not taken.(other) then
              if seen.(other) <> member && is_alike member other then take other
              else (
                seen.(other) <- member;
                Column.set column !kept other;
                incr kept)
          done;
          Column.truncate column !kept)
        (probes sets.(member) threshold frequency)
    else
      for other = 0 to count - 1 do
        if (not taken.(other)) && is_alike member other then take other
      done
  in
  let grow first =
    let waiting = Heap.create () in
    let take other =
      if not taken.(other) then (
        taken.(other) <- true;
        Heap.add waiting other)
    in
    take first;
    let rec go members =
      match Heap.pop waiting with
      | None -> List.rev members
      | Some member ->
          List.iter take (linked member);
          find_alike member take;
          go (member :: members)
    in
    go []
  in
  let rec all first =
    if first = count then []
    else if taken.(first) then all (first + 1)
    else
      let cluster = grow first in
      cluster :: all (first + 1)
  in
  all 0
