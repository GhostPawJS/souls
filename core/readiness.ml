(** Whether the evidence for a soul has crystallized: enough shards, from several sources, over some
    time, that say the same. *)

type options = {
  readiness : string option;  (** [converged] or [legacy] *)
  min_cluster_size : float;
  min_source_diversity : float;
  min_spread_days : float;
  threshold : float;  (** pending shards needed to look any closer *)
  cluster_threshold : float;
  expiry_days : float;
  now : float option;
}

let defaults =
  {
    readiness = None;
    min_cluster_size = 3.;
    min_source_diversity = 2.;
    min_spread_days = 1.;
    threshold = 3.;
    cluster_threshold = 0.5;
    expiry_days = 120.;
    now = None;
  }

type convergence = {
  converged : int;  (** clusters that are large enough and span at least two sources *)
  largest : int;
  trace_backed : int;
}

type t = {
  is_ready : bool;
  reason : string option;
  pending : int;
  source_diversity : int;
  age_spread_days : float;
  clusters : int;
  priority : float;
  convergence : convergence option;  (** not looked for in the legacy mode *)
}

type candidate = {
  id : int;
  content : string;
  source : string;
  occurred_at : float;
  inserted_at : float;
}

let candidate_of_row row =
  {
    id = Db.int row (Db.col 0 "id");
    content = Db.text row (Db.col 1 "content");
    source = Db.text row (Db.col 2 "source");
    occurred_at = Db.real row (Db.col 3 "occurred_at");
    inserted_at = Db.real row (Db.col 4 "inserted_at");
  }

(* Starts at the soul, as the pending shards of all others may be many more. SQLite cannot know. *)
let of_shards = " FROM shard_souls sr CROSS JOIN soul_shards ss ON ss.id = sr.shard_id WHERE sr.soul_id = ? AND ss.withdrawn_at IS NULL AND ss.status = 'pending' AND ss.sealed = 0 AND COALESCE(ss.occurred_at,ss.created_at) > ?"

let candidates db soul_id ~since =
  Db.all db
    ("SELECT ss.id AS id,ss.content AS content,ss.source AS source,COALESCE(ss.occurred_at,ss.created_at) AS occurred_at,COALESCE(ss.inserted_at,ss.created_at) AS inserted_at"
   ^ of_shards ^ " ORDER BY ss.created_at,ss.id")
    [ Db.of_int soul_id; Db.of_real since ]
    candidate_of_row

let count_distinct texts = List.length (List.sort_uniq compare texts)

(** How far the times of these shards lie apart. *)
let spread shards =
  let least, most =
    List.fold_left
      (fun (least, most) shard ->
        (Num.min least shard.occurred_at, Num.max most shard.occurred_at))
      (Float.infinity, Float.neg_infinity)
      shards
  in
  if shards = [] then 0. else most -. least

(** Whether two shards of different sources are at least [distance] apart. *)
let spans_sources shards ~distance =
  let spans : (string, float * float) Tbl.t = Tbl.create () in
  List.iter
    (fun { source; occurred_at = at; _ } ->
      let least, most = Option.value (Tbl.find spans source) ~default:(at, at) in
      Tbl.set spans source (Num.min least at, Num.max most at))
    shards;
  let spans = List.map (fun source -> (source, Option.get (Tbl.find spans source))) (Tbl.keys spans) in
  (* The latest of all, and the latest of any other source. *)
  let latest except =
    List.fold_left
      (fun found (source, (_, most)) ->
        if Some source = except then found
        else match found with Some (_, best) when best >= most -> found | _ -> Some (source, most))
      None spans
  in
  match latest None with
  | None -> false
  | Some (first, best) ->
      let second = latest (Some first) in
      List.exists
        (fun (source, (least, _)) ->
          if source <> first then best -. least >= distance
          else match second with Some (_, most) -> most -. least >= distance | None -> false)
        spans

(** The traces that back pending shards and are neither dropped nor replaced: shard, trace, weight.
    The order matters for sums of their weights. *)
let live_traces db soul_id ~since =
  if not (Schema.has_traces db) then []
  else
    Db.all db
      ("SELECT st.shard_id AS shard_id,st.trace_id AS trace_id,COALESCE(t.weight,1) AS weight FROM shard_traces st CROSS JOIN soul_traces t ON t.id=st.trace_id WHERE st.shard_id IN (SELECT ss.id"
      ^ of_shards ^ ") AND t.state IN (0,1) AND "
      ^ Trace.is_head ~has_merges:(Trace.has_merges db))
      [ Db.of_int soul_id; Db.of_real since ]
      (fun row ->
        ( Db.int row (Db.col 0 "shard_id"),
          Db.int row (Db.col 1 "trace_id"),
          Db.real row (Db.col 2 "weight") ))

(** For every shard, by its place, the places of those that share a trace with it. *)
let backing live shards =
  let place : (int, int) Tbl.t = Tbl.create () in
  Array.iteri (fun at shard -> Tbl.set place shard.id at) shards;
  let by_trace : (int, int list) Tbl.t = Tbl.create () in
  let by_shard : (int, int list) Tbl.t = Tbl.create () in
  let add table key value =
    Tbl.set table key (value :: Option.value (Tbl.find table key) ~default:[])
  in
  List.iter
    (fun (shard_id, trace_id, _) ->
      let at = Option.get (Tbl.find place shard_id) in
      add by_trace trace_id at;
      add by_shard at trace_id)
    live;
  let linked at =
    match Tbl.find by_shard at with
    | None -> []
    | Some traces ->
        Slice.concat_map (fun trace -> Option.value (Tbl.find by_trace trace) ~default:[]) traces
  in
  (Tbl.size by_shard, linked)

let check_options options =
  if not (Num.is_safe options.min_cluster_size && options.min_cluster_size >= 1.) then
    Fault.raise_ Validation "minClusterSize must be a positive integer"

let check_minimums options =
  if
    not
      (Num.is_integer options.min_source_diversity
      && options.min_source_diversity >= 1.
      && Num.is_finite options.min_spread_days
      && options.min_spread_days >= 0.)
  then
    Fault.raise_ Validation
      "minSourceDiversity must be a positive integer and minSpreadDays must be non-negative and \
       finite."

(** Looks at the evidence for one soul. Nothing if it is dormant or there is too little to judge. *)
let check db soul_id options =
  let is_legacy = Config.resolve_readiness db options.readiness = Legacy in
  check_options options;
  let now = match options.now with Some now -> now | None -> Clock.now () in
  check_minimums options;
  let since = now -. Num.unfused (options.expiry_days *. Calendar.day_ms) in
  let distance = options.min_spread_days *. Calendar.day_ms in
  let look (soul : Soul.t) shards =
    let pending = List.length shards in
    let source_diversity = count_distinct (List.map (fun shard -> shard.source) shards) in
    let age_spread_days = spread shards /. Calendar.day_ms in
    let result =
      {
        is_ready = false;
        reason = None;
        pending;
        source_diversity;
        age_spread_days;
        clusters = 0;
        priority = 0.;
        convergence =
          (if is_legacy then None else Some { converged = 0; largest = 0; trace_backed = 0 });
      }
    in
    let is_native shard = shard.occurred_at >= shard.inserted_at in
    let last_attuned = Option.value soul.last_attuned_at ~default:0. in
    if age_spread_days < options.min_spread_days then None
    else if spread (List.filter is_native shards) < distance && not (spans_sources shards ~distance)
    then
      let reason =
        if options.min_spread_days = 1. then
          "Age spread must span at least two sources by occurrence time."
        else
          "Occurrence spread must span at least "
          ^ Num.to_string options.min_spread_days
          ^ " days in native observations or across sources."
      in
      Some { result with reason = Some reason }
    else if float_of_int source_diversity < options.min_source_diversity then None
    else if not (List.exists (fun shard -> shard.occurred_at > last_attuned) shards) then None
    else
      let live = live_traces db soul_id ~since in
      let shards = Array.of_list shards in
      let trace_backed, linked = backing live shards in
      let clusters =
        Similar.clusters
          (Array.map (fun shard -> shard.content) shards)
          ~threshold:options.cluster_threshold
          ~linked:(if is_legacy || options.cluster_threshold > 1. then fun _ -> [] else linked)
      in
      let spans_two members =
        count_distinct (List.map (fun at -> shards.(at).source) members) >= 2
      in
      let is_converged members =
        float_of_int (List.length members) >= options.min_cluster_size && spans_two members
      in
      let converged = List.length (List.filter is_converged clusters) in
      let largest = List.fold_left (fun most members -> max most (List.length members)) 0 clusters in
      let result =
        {
          result with
          clusters = List.length clusters;
          convergence =
            (if is_legacy then None else Some { converged; largest; trace_backed });
        }
      in
      if is_legacy && result.clusters < 2 then None
      else if (not is_legacy) && converged = 0 then
        Some
          {
            result with
            reason = Some "Requires a converged cluster spanning at least two sources.";
          }
      else
        let anchor = Option.value soul.last_attuned_at ~default:soul.created_at in
        let recency = 1. /. Num.max 1. ((now -. anchor) /. Calendar.day_ms) in
        let backing =
          if is_legacy || live = [] then 1.
          else
            1.
            +. List.fold_left (fun sum (_, _, weight) -> sum +. weight) 0. live
               /. float_of_int (List.length live)
        in
        Some
          {
            result with
            is_ready = true;
            priority =
              float_of_int pending *. float_of_int source_diversity *. age_spread_days *. recency
              *. backing;
          }
  in
  match Soul.find db soul_id with
  | Some ({ deleted_at = None; _ } as soul) ->
      let shards = candidates db soul_id ~since in
      if float_of_int (List.length shards) < options.threshold then None else look soul shards
  | _ -> None

let is_ready db soul_id options =
  match check db soul_id options with Some { is_ready; _ } -> is_ready | None -> false

(** All souls that are ready, the most urgent first. *)
let ready_souls db options =
  Db.all db "SELECT id FROM souls WHERE deleted_at IS NULL" [] (fun row -> Db.int row (Db.col 0 "id"))
  |> List.filter_map (fun id ->
         match check db id options with
         | Some ({ is_ready = true; _ } as found) -> Some (id, found)
         | _ -> None)
  |> List.stable_sort (fun (_, a) (_, b) -> Slice.descending a.priority b.priority)
