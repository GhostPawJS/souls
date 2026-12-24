(** Obvious versions of what the engine does in clever ways. *)

open Souls_engine

(** Every three neighbouring UTF-16 units, in lower case, single-spaced and with two spaces around. *)
let grams text =
  let units = Array.to_list (Text.units ("  " ^ Text.collapse_spaces (Text.lowercase text) ^ "  ")) in
  let rec triples = function
    | a :: (b :: c :: _ as rest) -> (a, b, c) :: triples rest
    | _ -> []
  in
  List.sort_uniq compare (triples units)

let likeness a b =
  let a = grams a and b = grams b in
  let common = List.length (List.filter (fun gram -> List.mem gram b) a) in
  float_of_int common /. float_of_int (List.length a + List.length b - common)

(** Groups grow from their first member by the lowest index that is connected to any member. *)
let clusters ?(linked = fun _ _ -> false) texts ~threshold =
  let count = Array.length texts in
  let is_connected =
    Array.init count (fun a ->
        Array.init count (fun b -> linked a b || likeness texts.(a) texts.(b) >= threshold))
  in
  let rec grow members left =
    match List.find_opt (fun other -> List.exists (fun known -> is_connected.(known).(other)) members) left with
    | Some next -> grow (members @ [ next ]) (List.filter (( <> ) next) left)
    | None -> (members, left)
  in
  let rec all = function
    | [] -> []
    | first :: rest ->
        let cluster, left = grow [ first ] rest in
        cluster :: all left
  in
  all (List.init count Fun.id)

type shard = {
  content : string;
  source : string;
  occurred : float;
  inserted : float;
  traces : int list;  (** those that count *)
}

(** What there is to say about the pending shards of a soul that was not looked after since. *)
let readiness shards (options : Readiness.options) =
  let count list = List.length (List.sort_uniq compare list) in
  let pairs = List.concat_map (fun a -> List.map (fun b -> (a, b)) shards) shards in
  let distance = options.min_spread_days *. Sample.day in
  let apart (a, b) = Float.abs (a.occurred -. b.occurred) in
  let widest = List.fold_left (fun most pair -> Float.max most (apart pair)) 0. pairs in
  let is_native shard = shard.occurred >= shard.inserted in
  let is_spread ((a, b) as pair) =
    distance = 0. || (apart pair >= distance && ((is_native a && is_native b) || a.source <> b.source))
  in
  let all = Array.of_list shards in
  let clusters =
    clusters (Array.map (fun shard -> shard.content) all) ~threshold:options.cluster_threshold
      ~linked:(fun a b -> List.exists (fun trace -> List.mem trace all.(b).traces) all.(a).traces)
    |> List.map (List.map (fun at -> all.(at)))
  in
  let sources shards = count (List.map (fun shard -> shard.source) shards) in
  let is_converged cluster =
    float_of_int (List.length cluster) >= options.min_cluster_size && sources cluster >= 2
  in
  if
    shards = []
    || float_of_int (List.length shards) < options.threshold
    || widest < distance
    || (List.exists is_spread pairs && float_of_int (sources shards) < options.min_source_diversity)
  then `Nothing
  else if not (List.exists is_spread pairs) then `Not_spread
  else if List.exists is_converged clusters then
    `Ready
      ( List.length clusters,
        List.length (List.filter is_converged clusters),
        List.fold_left (fun most cluster -> max most (List.length cluster)) 0 clusters )
  else `Not_converged (List.length clusters)
