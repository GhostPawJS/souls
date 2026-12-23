(** What the shards of a soul say about it, for somebody who is about to refine it. *)

type alignment = Novel | Reinforcing of { trait_id : int; similarity : float }

type cluster = {
  members : Shard.t list;
  size : int;  (** how many there are, shown or not *)
  weight : float;
  source_diversity : int;
  freshness : float;
  alignment : alignment;
  shared_with : (int * int) list;  (** other souls, and how many of the shards are theirs too *)
}

type signal = {
  trait_id : int;
  principle : string;
  tenure : float;  (** its share of the life of the soul *)
  citations : int;
  density : float;  (** citations a day *)
  redundancy : float;  (** its likeness to the essence *)
  is_stale : bool;
  survived : int;  (** level-ups *)
}

type tension = { trait_a : int; trait_b : int; principle_a : string; principle_b : string }
type suggestion = { trait_ids : int list; principles : string list; similarity : float }
type candidate = { trait_id : int; principle : string; score : float }

type report = {
  soul_id : int;
  pending : int;
  clusters : cluster list;
  signals : signal list;
  tensions : tension list;
  consolidations : suggestion list;
  promotions : candidate list;
  actions : string list;
  velocity : float;
  backing : (int * (int * Trace.state) list) list;  (** shards and the traces behind them *)
}

(* {1 Clusters} *)

let default_cluster_threshold = 0.4

let cluster ?(threshold = default_cluster_threshold) shards ~now =
  let shards = Array.of_list shards in
  let of_places places =
    let members = List.map (fun at -> shards.(at)) places in
    let size = List.length members in
    let source_diversity =
      Readiness.count_distinct (List.map (fun (shard : Shard.t) -> shard.source) members)
    in
    let fresh sum (shard : Shard.t) =
      let age = (now -. shard.created_at) /. Calendar.day_ms in
      sum +. Num.exp (-.age /. 60.)
    in
    let freshness = List.fold_left fresh 0. members /. float_of_int size in
    {
      members;
      size;
      weight = float_of_int (size * source_diversity) *. freshness;
      source_diversity;
      freshness;
      alignment = Novel;
      shared_with = [];
    }
  in
  List.map of_places
    (Similar.clusters (Array.map (fun (shard : Shard.t) -> shard.content) shards) ~threshold)

let c_id = Db.col 0 "id"

type aligned = {
  grams : (int * Grams.t) list;  (** active traits *)
  cited : (int * int) list;  (** shards and active traits that cite them, by trait *)
}

let aligned db soul_id =
  {
    grams =
      Db.all db "SELECT id, principle FROM soul_traits WHERE soul_id = ? AND status = 'active'"
        [ Db.of_int soul_id ]
        (fun row -> (Db.int row c_id, Grams.of_text (Db.text row (Db.col 1 "principle"))));
    cited =
      Db.all db
        "SELECT sc.shard_id AS shard_id, sc.trait_id AS trait_id FROM shard_citations sc JOIN soul_traits t ON t.id = sc.trait_id WHERE sc.shard_id IN (SELECT id FROM soul_shards WHERE withdrawn_at IS NULL) AND t.soul_id = ? AND t.status = 'active' ORDER BY sc.trait_id"
        [ Db.of_int soul_id ]
        (fun row -> (Db.int row (Db.col 0 "shard_id"), Db.int row (Db.col 1 "trait_id")));
  }

(** The trait that a cluster speaks for: one that cites it, else the one worded most alike. *)
let alignment { grams; cited } members =
  let texts = List.map (fun (shard : Shard.t) -> Grams.of_text shard.content) members in
  let likeness trait =
    List.fold_left
      (fun most text -> Num.max most (Similar.grams text trait))
      Float.neg_infinity texts
  in
  let is_member id = List.exists (fun (shard : Shard.t) -> shard.id = id) members in
  match List.find_opt (fun (shard_id, _) -> is_member shard_id) cited with
  | Some (_, trait_id) ->
      Reinforcing { trait_id; similarity = likeness (List.assoc trait_id grams) }
  | None ->
      List.fold_left
        (fun best (trait_id, trait) ->
          let similarity = likeness trait in
          match best with
          | Reinforcing { similarity = most; _ } when similarity <= most -> best
          | _ when similarity >= 0.15 -> Reinforcing { trait_id; similarity }
          | _ -> best)
        Novel grams

(** Other souls that share members. *)
let sharing soul_id members =
  let counts : (int, int) Tbl.t = Tbl.create () in
  List.iter
    (fun (shard : Shard.t) ->
      List.iter
        (fun id ->
          if id <> soul_id then
            Tbl.set counts id (1 + Option.value (Tbl.find counts id) ~default:0))
        shard.soul_ids)
    members;
  List.map (fun id -> (id, Option.get (Tbl.find counts id))) (List.sort compare (Tbl.keys counts))

(* {1 Traits} *)

let default_stale_days = 90.

let signals ?(stale_days = default_stale_days) db soul_id ~now =
  match Soul.find db soul_id with
  | None -> []
  | Some soul ->
      let days since = (now -. since) /. Calendar.day_ms in
      let soul_age = Num.max 1. (days soul.created_at) in
      let stale_ms = stale_days *. Calendar.day_ms in
      let essence = Grams.of_text soul.essence in
      Db.all db
        "SELECT t.id AS id, t.principle AS principle, t.generation AS generation, t.created_at AS created_at, MAX(sc.created_at) AS cited_at, COUNT(DISTINCT sc.shard_id) AS citations FROM soul_traits t LEFT JOIN shard_citations sc ON sc.trait_id = t.id AND sc.shard_id IN (SELECT id FROM soul_shards WHERE withdrawn_at IS NULL) WHERE t.soul_id = ? AND t.status = 'active' GROUP BY t.id"
        [ Db.of_int soul_id ]
        (fun row ->
          let principle = Db.text row (Db.col 1 "principle") in
          let created_at = Db.real row (Db.col 3 "created_at") in
          let evidence_at =
            Option.value (Db.real_opt row (Db.col 4 "cited_at")) ~default:created_at
          in
          let citations = Db.int row (Db.col 5 "citations") in
          let age = days created_at in
          {
            trait_id = Db.int row c_id;
            principle;
            tenure = Num.min 1. (age /. soul_age);
            citations;
            density = float_of_int citations /. Num.max 1. age;
            redundancy = Similar.grams (Grams.of_text principle) essence;
            is_stale = now -. evidence_at > stale_ms;
            survived = max 0 (soul.level - Db.int row (Db.col 2 "generation"));
          })

let rec pairs = function
  | [] -> []
  | first :: rest -> List.map (fun other -> (first, other)) rest @ pairs rest

(** Principles that share words, of which only one says no. The cues are English; callers may add
    their own. *)
let tensions ?(negations = []) signals =
  let negations = List.map Text.lowercase negations in
  let read (signal : signal) =
    let words = Wording.words signal.principle in
    ( signal,
      Wording.is_negated signal.principle
      || List.exists (fun word -> List.mem word (Wording.letters signal.principle)) negations,
      words )
  in
  List.filter_map
    (fun (((a : signal), a_negated, a_words), ((b : signal), b_negated, b_words)) ->
      let is_shared word = Text.length word > 3 && List.mem word a_words in
      if a_negated <> b_negated && List.compare_length_with (List.filter is_shared b_words) 2 >= 0
      then
        Some
          {
            trait_a = a.trait_id;
            trait_b = b.trait_id;
            principle_a = a.principle;
            principle_b = b.principle;
          }
      else None)
    (pairs (List.map read signals))

let describe_tension t =
  "Possible negation asymmetry: \"" ^ t.principle_a ^ "\" vs \"" ^ t.principle_b ^ "\""

(** Traits that say nearly the same. *)
let consolidations ?(threshold = 0.3) (signals : signal list) =
  let read (signal : signal) = (signal, Grams.of_text signal.principle) in
  pairs (List.map read signals)
  |> List.filter_map (fun (((a : signal), a_grams), ((b : signal), b_grams)) ->
         let similarity = Similar.grams a_grams b_grams in
         if similarity >= threshold then
           Some
             {
               trait_ids = [ a.trait_id; b.trait_id ];
               principles = [ a.principle; b.principle ];
               similarity;
             }
         else None)
  |> List.stable_sort (fun (a : suggestion) (b : suggestion) ->
         Slice.descending a.similarity b.similarity)

(** Traits that are old, well evidenced and half a part of the essence already. *)
let promotions (signals : signal list) =
  List.filter_map
    (fun (signal : signal) ->
      let score = signal.tenure *. signal.density *. signal.redundancy in
      if score > 0. then Some { trait_id = signal.trait_id; principle = signal.principle; score }
      else None)
    signals
  |> List.stable_sort (fun a b -> Slice.descending a.score b.score)

(** Growth of the number of new shards from one fortnight to the next. *)
let velocity db soul_id ~now =
  let window = 14. *. Calendar.day_ms in
  let count from until =
    Shard.count_of db
      "SELECT COUNT(*) AS count FROM shard_souls sr CROSS JOIN soul_shards ss ON ss.id = sr.shard_id WHERE sr.soul_id = ? AND ss.created_at >= ? AND ss.created_at < ?"
      [ Db.of_int soul_id; Db.of_real from; Db.of_real until ]
  in
  let recent = count (now -. window) now in
  let previous = count (now -. window -. window) (now -. window) in
  if previous = 0 then if recent > 0 then 1. else 0.
  else float_of_int (recent - previous) /. float_of_int previous

(* {1 Actions} *)

type basis = {
  signals : signal list;
  clusters : cluster list;
  consolidations : suggestion list;
  promotions : candidate list;
}

let actions ?(trait_limit = Trait.default_limit) ?(redundancy_threshold = 0.3) basis =
  let some count text = if count > 0 then [ string_of_int count ^ text ] else [] in
  let counted count singular plural = if count = 1 then singular else plural in
  let trait count text = some count (counted count " trait" " traits" ^ text) in
  let count test list = List.length (List.filter test list) in
  let is_active id = List.exists (fun (signal : signal) -> signal.trait_id = id) basis.signals in
  let is_cited cluster =
    List.exists (fun (shard : Shard.t) -> List.exists is_active shard.trait_ids) cluster.members
  in
  let uncited = List.filter (fun cluster -> not (is_cited cluster)) basis.clusters in
  let novel = List.filter (fun cluster -> cluster.alignment = Novel) uncited in
  let repeated =
    count
      (fun cluster ->
        List.compare_length_with cluster.members 2 >= 0 && cluster.source_diversity >= 2)
      novel
  in
  let active = List.length basis.signals in
  let similar = List.length basis.consolidations in
  let uncited = List.length uncited in
  trait
    (count (fun signal -> signal.is_stale) basis.signals)
    {js| flagged stale — review for revision or revert|js}
  @ trait
      (count (fun signal -> signal.redundancy > redundancy_threshold) basis.signals)
      {js| redundant with essence — consider promoting or removing|js}
  @ some uncited
      (counted uncited " uncited cluster; " " uncited clusters; "
      ^ string_of_int (List.length novel)
      ^ " semantically novel (not aligned with any trait)")
  @ some repeated
      (counted repeated " semantically novel cluster" " semantically novel clusters"
      ^ {js| with repeated evidence across sources — consider adding a new trait|js})
  @ (if float_of_int active >= trait_limit then
       [
         "Soul at trait capacity (" ^ string_of_int active ^ "/" ^ Num.to_string trait_limit
         ^ {js|) — level-up recommended|js};
       ]
     else [])
  @ some similar (counted similar " trait pair" " trait pairs" ^ " are consolidation candidates")
  @ trait
      (List.length (Slice.take 3 basis.promotions))
      " are strong promotion candidates (old, evidenced, overlaps essence)"

(* {1 Report} *)

type options = {
  query : string option;
  tags : string list;
  expiry_days : float option;
  stale_days : float option;
  cluster_threshold : float option;
  negations : string list;
  shown_members : float;  (** of each cluster *)
  is_full : bool;
}

let defaults =
  {
    query = None;
    tags = [];
    expiry_days = None;
    stale_days = None;
    cluster_threshold = None;
    negations = [];
    shown_members = 5.;
    is_full = false;
  }

let report db soul_id options ~now =
  Soul.demand db soul_id;
  let filter =
    { Shard.any with soul_id = Some soul_id; tags = options.tags; expiry_days = options.expiry_days }
  in
  let query = match options.query with Some "" -> None | query -> query in
  let shards = Shard.list ?query db filter ~now in
  let aligned = aligned db soul_id in
  let clusters =
    cluster ?threshold:options.cluster_threshold shards ~now
    |> List.stable_sort (fun a b -> Slice.descending a.weight b.weight)
    |> List.map (fun cluster ->
           {
             cluster with
             alignment = alignment aligned cluster.members;
             shared_with = sharing soul_id cluster.members;
           })
  in
  let signals = signals ?stale_days:options.stale_days db soul_id ~now in
  let consolidations = consolidations signals and promotions = promotions signals in
  {
    soul_id;
    pending = List.length shards;
    clusters;
    signals;
    tensions = tensions signals ~negations:options.negations;
    consolidations;
    promotions;
    actions = actions { signals; clusters; consolidations; promotions };
    velocity = velocity db soul_id ~now;
    backing =
      List.filter_map
        (fun (shard : Shard.t) ->
          match Trace.behind_shard db shard.id with [] -> None | traces -> Some (shard.id, traces))
        shards;
  }

(** Which traces a shard has behind it; to be applied to the report once for all shards. *)
let behind report =
  let known = Tbl.create () in
  List.iter (fun (id, traces) -> Tbl.set known id traces) report.backing;
  fun (shard : Shard.t) -> Option.value (Tbl.find known shard.id) ~default:[]

let shown options members = Slice.take (Slice.whole (Num.max 0. options.shown_members)) members

(* {1 Markdown} *)

let markdown report options =
  let behind = behind report in
  let percent value digits = Num.fixed (value *. 100.) digits ^ "%" in
  let section title = function [] -> [] | lines -> (("## " ^ title) :: "" :: lines) @ [ "" ] in
  let cluster index cluster =
    let shown = shown options cluster.members in
    let remaining = cluster.size - List.length shown in
    [
      "### Cluster "
      ^ string_of_int (index + 1)
      ^ {js| — weight |js} ^ Num.fixed cluster.weight 2
      ^ (match cluster.alignment with
        | Reinforcing { trait_id; _ } -> {js| · reinforcing trait #|js} ^ Num.show trait_id
        | Novel -> {js| · novel|js});
      "*" ^ string_of_int cluster.size
      ^ (if cluster.size = 1 then " shard" else " shards")
      ^ {js| · |js}
      ^ string_of_int cluster.source_diversity
      ^ {js| source(s) · freshness |js} ^ percent cluster.freshness 1 ^ "*";
    ]
    @ (match cluster.shared_with with
      | [] -> []
      | shared ->
          let soul (id, count) =
            "soul #" ^ Num.show id ^ " (" ^ string_of_int count ^ " shared)"
          in
          [ "*Also attributed to: " ^ Text.concat ", " (List.map soul shared) ^ "*" ])
    @ [ "" ]
    @ Slice.concat_map
        (fun (shard : Shard.t) ->
          ("- " ^ shard.content ^ " *(" ^ shard.source ^ ")*")
          :: List.map
               (fun (id, state) ->
                 "  backs: trace #" ^ Num.show id ^ " (" ^ Trace.state_name state ^ ")")
               (behind shard))
        shown
    @ (if remaining > 0 then [ "+" ^ string_of_int remaining ^ " more" ] else [])
    @ [ "" ]
  in
  let signal (s : signal) =
    Text.concat " | "
      [
        "| " ^ s.principle;
        string_of_int s.citations;
        Num.fixed s.density 3;
        percent s.redundancy 1;
        (if s.is_stale then "yes |" else "no |");
      ]
  in
  let clusters = report.clusters in
  Text.concat "\n"
    ([
       "# Evidence Report";
       "";
       "**Soul ID:** " ^ Num.show report.soul_id ^ {js| · **Pending shards:** |js}
       ^ string_of_int report.pending ^ {js| · **Velocity:** |js} ^ percent report.velocity 1;
       "";
     ]
    @ section "Suggested Actions" (List.map (fun action -> "- " ^ action) report.actions)
    @ (if clusters = [] then []
       else
         ("## Evidence Clusters (" ^ string_of_int (List.length clusters) ^ ")")
         :: ""
         :: Slice.concat_map Fun.id (List.mapi cluster clusters))
    @ section "Trait Signals"
        (if report.signals = [] then []
         else
           "| Trait | Citations | Density | Redundancy | Stale |"
           :: "|-------|-----------|---------|------------|-------|"
           :: List.map signal report.signals)
    @ section "Detected Tensions" (List.map (fun t -> "- " ^ describe_tension t) report.tensions)
    @ section "Consolidation Suggestions"
        (List.map
           (fun (s : suggestion) ->
             "- [similarity: " ^ percent s.similarity 1 ^ "] " ^ Text.concat " | " s.principles)
           report.consolidations)
    @ section "Promotion Candidates"
        (List.map
           (fun (c : candidate) -> "- [score: " ^ Num.fixed c.score 4 ^ "] " ^ c.principle)
           report.promotions))
