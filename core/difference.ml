(** The lines by which one text differs from another. *)

type edit = Added of string | Removed of string

(** The shortest way from [old] to [current], along their longest common subsequence. Where there
    is a choice, lines are added before others are removed. *)
let edits old current =
  let olds = Array.length old and news = Array.length current in
  (* Lines that both begin or end with are common whatever is between them. *)
  let rec same_start at =
    if at < olds && at < news && old.(at) = current.(at) then same_start (at + 1) else at
  in
  let start = same_start 0 in
  let olds = olds - start and news = news - start in
  let old at = old.(start + at) and current at = current.(start + at) in
  let width = news + 1 in
  (* The length of the longest common subsequence of what follows. *)
  let lengths = Array.make ((olds + 1) * width) 0 in
  for i = olds - 1 downto 0 do
    for j = news - 1 downto 0 do
      lengths.((i * width) + j) <-
        (if old i = current j then lengths.(((i + 1) * width) + j + 1) + 1
         else max lengths.(((i + 1) * width) + j) lengths.((i * width) + j + 1))
    done
  done;
  let rec walk i j edits =
    if i = olds && j = news then List.rev edits
    else if i < olds && j < news && old i = current j then walk (i + 1) (j + 1) edits
    else if j < news && (i = olds || lengths.((i * width) + j + 1) >= lengths.(((i + 1) * width) + j))
    then walk i (j + 1) (Added (current j) :: edits)
    else walk (i + 1) j (Removed (old i) :: edits)
  in
  walk 0 0 []
