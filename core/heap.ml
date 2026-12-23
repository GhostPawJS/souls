(** Numbers that are taken out in ascending order. *)

type t = int Column.t

let create : unit -> t = Column.create

let add heap value =
  Column.add heap value;
  let rec rise at =
    let parent = (at - 1) / 2 in
    if at > 0 && Column.get heap parent > value then (
      Column.set heap at (Column.get heap parent);
      rise parent)
    else Column.set heap at value
  in
  rise (Column.length heap - 1)

let pop heap =
  let size = Column.length heap - 1 in
  if size < 0 then None
  else
    let least = Column.get heap 0 and last = Column.get heap size in
    Column.truncate heap size;
    let rec sink at =
      let left = (2 * at) + 1 in
      if left >= size then Column.set heap at last
      else
        let right = left + 1 in
        let child =
          if right < size && Column.get heap right < Column.get heap left then right else left
        in
        if Column.get heap child < last then (
          Column.set heap at (Column.get heap child);
          sink child)
        else Column.set heap at last
    in
    if size > 0 then sink 0;
    Some least
