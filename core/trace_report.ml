(** Traces from afar: chains, statistics, and what changed. *)

(* {1 Chains} *)

type chain = { traces : Trace.t list; certainty : float option }

let c_id = Db.col 0 "id"
let c_depth = Db.col 1 "depth"

(** The head of the line that a trace belongs to and everything before it: ids by distance. *)
let line db id ~has_merges =
  match
    Db.one db
      (Trace.successors ~has_merges ^ " SELECT id FROM chain ORDER BY depth DESC LIMIT 1")
      [ Db.of_int id ]
      (fun row -> Db.int row c_id)
  with
  | None -> []
  | Some head ->
      Db.all db
        (Trace.ancestors ~has_merges
        ^ " SELECT id,min(depth) AS depth FROM chain GROUP BY id ORDER BY depth,id")
        [ Db.of_int head ]
        (fun row -> (Db.int row c_id, Db.int row c_depth))

(** The weights along a line; every step back counts half. *)
let certainty weighted =
  let share depth = Num.pow2 (-depth) in
  let total = List.fold_left (fun sum (depth, _) -> sum +. share depth) 0. weighted in
  List.fold_left
    (fun sum (depth, weight) -> sum +. Num.unfused (Option.value weight ~default:1. *. share depth))
    0. weighted
  /. total

let chain db id =
  let nothing = { traces = []; certainty = None } in
  if not (Schema.has_traces db) then nothing
  else
    match line db id ~has_merges:(Trace.has_merges db) with
    | [] -> nothing
    | line ->
        let traces = List.map (fun (id, _) -> Option.get (Trace.read db id)) line in
        {
          traces;
          certainty =
            Some
              (certainty (List.map2 (fun (_, depth) (t : Trace.t) -> (depth, t.weight)) line traces));
        }

(* {1 Statistics} *)

type settled = { finished : int; dropped : int; overdue : int; rate : float option }

type overdue = {
  soul_id : int;
  count : int;
  owner : int;
  counterpart : int;
  subject : int;
}

type stats = {
  overdue_owned : (int * int) list;  (** souls that own overdue traces, and how many *)
  overdue_linked : overdue list;
  settled : settled;  (** between the two souls asked for *)
  settled_promises : settled;  (** the same for traces tagged [promise] *)
  heads_total : int;
  chains : (int * float) list;  (** heads and their certainty *)
  weights_total : int;
  weights : (int * float) list;  (** traces and their weight after decay *)
}

let nothing_settled = { finished = 0; dropped = 0; overdue = 0; rate = None }

let settled db filtered ~soul_id ~with_soul_id ~include_retired ~now ~tagged =
  match (soul_id, with_soul_id) with
  | Some _, Some other ->
      let conditions =
        filtered
        @ [
            ("t.due_at IS NOT NULL", []);
            ( "EXISTS (SELECT 1 FROM soul_trace_souls l WHERE l.trace_id=t.id AND l.soul_id=?"
              ^ (if include_retired then ""
                 else " AND EXISTS (SELECT 1 FROM souls s WHERE s.id=l.soul_id AND s.deleted_at IS NULL)")
              ^ ")",
              [ Db.of_int other ] );
          ]
        @
        if tagged then
          [
            ( "EXISTS (SELECT 1 FROM soul_trace_tags g WHERE g.trace_id=t.id AND g.tag='promise')",
              [] );
          ]
        else []
      in
      Option.get
        (Db.one db
           ("SELECT COALESCE(SUM(t.state=1),0) AS done,COALESCE(SUM(t.state=2),0) AS dropped,COALESCE(SUM(t.state=0 AND t.due_at<?),0) AS overdue"
           ^ Trace_list.from conditions)
           (Db.of_real now :: Trace_list.params conditions)
           (fun row ->
             let finished = Db.int row (Db.col 0 "done") in
             let dropped = Db.int row (Db.col 1 "dropped") in
             let overdue = Db.int row (Db.col 2 "overdue") in
             let all = finished + dropped + overdue in
             {
               finished;
               dropped;
               overdue;
               rate =
                 (if all = 0 then None else Some (float_of_int finished /. float_of_int all));
             }))
  | _ -> nothing_settled

let c_soul_id = Db.col 0 "soul_id"
let c_count = Db.col 1 "count"

(** Overdue traces by soul, as many rows of [select] as there are souls. *)
let overdue_by_soul db filtered ~soul_id ~include_retired ~now ~select ~only_owned read =
  let conditions =
    filtered
    @ (if only_owned then [ ("l.role=0", []) ] else [])
    @ [ ("t.state=0", []); ("t.due_at<?", [ Db.of_real now ]) ]
    @ (if include_retired then [] else [ ("s.deleted_at IS NULL", []) ])
    @ match soul_id with Some id -> [ ("l.soul_id=?", [ Db.of_int id ]) ] | None -> []
  in
  Db.all db
    ("SELECT l.soul_id AS soul_id," ^ select
   ^ " FROM soul_traces t JOIN soul_trace_souls l ON l.trace_id=t.id JOIN souls s ON s.id=l.soul_id"
    ^ Trace_list.where conditions ^ " GROUP BY l.soul_id ORDER BY l.soul_id")
    (Trace_list.params conditions) read

(** Leaves out as many of the newest traces as [options] skip. *)
let skipping (options : Trace_list.options) conditions =
  if options.offset = 0. then conditions
  else
    [
      ( "t.id IN (SELECT t.id" ^ Trace_list.from conditions ^ Trace_list.newest_first
        ^ " LIMIT -1 OFFSET ?)",
        Trace_list.params conditions @ [ Db.of_real options.offset ] );
    ]

let stats db ?with_soul_id ?(half_life = 30.) (options : Trace_list.options) =
  let now = Moment.now options.context in
  if not (Num.is_finite half_life && half_life > 0.) then
    Fault.raise_ Validation "halfLifeDays must be positive";
  if not (Schema.has_traces db) then
    {
      overdue_owned = [];
      overdue_linked = [];
      settled = nothing_settled;
      settled_promises = nothing_settled;
      heads_total = 0;
      chains = [];
      weights_total = 0;
      weights = [];
    }
  else (
    Trace_list.check_bounds 0. options.offset;
    let has_merges = Trace.has_merges db in
    let filtered = skipping options (Trace_list.conditions options ~has_merges) in
    let include_retired = options.include_retired and soul_id = options.soul_id in
    let settled = settled db filtered ~soul_id ~with_soul_id ~include_retired ~now in
    let settled_all = settled ~tagged:false and settled_promises = settled ~tagged:true in
    let overdue_by_soul select ~only_owned read =
      overdue_by_soul db filtered ~soul_id ~include_retired ~now ~select ~only_owned read
    in
    let overdue_owned =
      overdue_by_soul "count(*) AS count" ~only_owned:true (fun row ->
          (Db.int row c_soul_id, Db.int row c_count))
    in
    let overdue_linked =
      overdue_by_soul
        "count(DISTINCT t.id) AS count,sum(l.role=0) AS owner,sum(l.role=1) AS counterpart,sum(l.role=2) AS subject"
        ~only_owned:false (fun row ->
          {
            soul_id = Db.int row c_soul_id;
            count = Db.int row c_count;
            owner = Db.int row (Db.col 2 "owner");
            counterpart = Db.int row (Db.col 3 "counterpart");
            subject = Db.int row (Db.col 4 "subject");
          })
    in
    let count conditions =
      Shard.count_of db
        ("SELECT count(*) AS count" ^ Trace_list.from conditions)
        (Trace_list.params conditions)
    in
    let weights_total = count filtered in
    let heads = filtered @ [ (Trace.is_head ~has_merges, []) ] in
    let heads_total = if options.include_superseded then count heads else weights_total in
    (* "All" has always meant as many weights as there are heads. *)
    let limit =
      if options.all then float_of_int heads_total else Option.value options.limit ~default:20.
    in
    if not (Num.is_safe limit && limit >= 0.) then
      Fault.raise_ Validation "limit must be a non-negative integer";
    let top select conditions read =
      Db.all db
        ("SELECT t.id AS id" ^ select ^ Trace_list.from conditions ^ Trace_list.newest_first ^ " LIMIT ?")
        (Trace_list.params conditions @ [ Db.of_real limit ])
        read
    in
    let weights =
      match
        Db.all db
          ("SELECT t.id AS id,COALESCE(t.weight,1)*pow(0.5,(?-t.created_at)/86400000.0/?) AS weight"
          ^ Trace_list.from filtered ^ Trace_list.newest_first ^ " LIMIT ?")
          ((Db.of_real now :: Db.of_real half_life :: Trace_list.params filtered)
          @ [ Db.of_real limit ])
          (fun row -> (Db.int row c_id, Db.real row (Db.col 1 "weight")))
      with
      | weights -> weights
      (* Builds of SQLite for browsers may lack it. *)
      | exception error when Text.contains (Fault.message error) "no such function: pow" ->
          top ",COALESCE(t.weight,1) AS weight,t.created_at AS created_at" filtered
            (fun row ->
              let age = now -. Db.real row (Db.col 2 "created_at") in
              ( Db.int row c_id,
                Db.real row (Db.col 1 "weight")
                *. Num.pow 0.5 (age /. Calendar.day_ms /. half_life) ))
      | exception error -> Fault.rethrow error
    in
    let weight_of id =
      Db.one db "SELECT weight FROM soul_traces WHERE id=?" [ Db.of_int id ] (fun row ->
          Db.real_opt row (Db.col 0 "weight"))
      |> Option.join
    in
    let chains =
      List.map
        (fun head ->
          ( head,
            certainty (List.map (fun (id, depth) -> (depth, weight_of id)) (line db head ~has_merges)) ))
        (top "" heads (fun row -> Db.int row c_id))
    in
    {
      overdue_owned;
      overdue_linked;
      settled = settled_all;
      settled_promises;
      heads_total;
      chains;
      weights_total;
      weights;
    })

(* {1 Changes} *)

type changes = {
  page : Trace_list.page;
  shards : Json.t list;
  revisions : Json.t list;
  level_ups : Json.t list;
  attunements : Json.t list;
  newly_due : Trace.t list;
  since : float;
  cursor : float;  (** up to when; where to go on next time *)
}

(** [created_at] becomes [createdAt]. *)
let camel name =
  match Text.split_on "_" name with
  | [] -> name
  | first :: rest ->
      Text.concat ""
        (first
        :: List.map
             (fun part ->
               let code = if part = "" then 0 else Text.code part 0 in
               if code >= 97 && code <= 122 then Text.capitalize part else "_" ^ part)
             rest)

let record row = Json.record (List.map (fun (name, value) -> (camel name, value)) (Db.fields row))

(** What changed after [since], up to now. *)
let changed_since db since (options : Trace_list.options) =
  let cursor = Moment.now options.context in
  let limit = Option.value options.limit ~default:100. and offset = options.offset in
  Trace_list.check_bounds limit offset;
  let since = Moment.resolve since ~field:"since" options.context in
  let span column = column ^ ">? AND " ^ column ^ "<=?" in
  let during = [ Db.of_real since; Db.of_real cursor ] in
  let page =
    if not (Schema.has_traces db) then Trace_list.empty
    else
      let conditions =
        Trace_list.conditions
          { options with include_retired = true; include_superseded = true }
          ~has_merges:(Trace.has_merges db)
        @ [ (span "t.updated_at", during) ]
      in
      let from = Trace_list.from conditions and params = Trace_list.params conditions in
      let traces =
        Db.all db
          ("SELECT " ^ Trace.columns ^ from ^ Trace_list.newest_first ^ " LIMIT ? OFFSET ?")
          (params
          @ [ Db.of_real (if options.all then -1. else limit); Db.of_real offset ])
          Trace.of_row
      in
      let total = Shard.count_of db ("SELECT count(*) AS count" ^ from) params in
      {
        traces = Trace.complete_all db traces;
        total;
        next = Trace_list.next_offset ~offset ~shown:(List.length traces) ~total;
      }
  in
  let newly_due =
    if not (Schema.has_traces db) then []
    else
      let conditions =
        Trace_list.conditions
          { Trace_list.any with state = Some Open }
          ~has_merges:(Trace.has_merges db)
        @ [ (span "t.due_at", during) ]
      in
      Db.all db
        ("SELECT " ^ Trace.columns ^ Trace_list.from conditions ^ Trace_list.newest_first)
        (Trace_list.params conditions) Trace.of_row
      |> Trace.complete_all db
  in
  let rows sql = Db.all db sql during record in
  let created table =
    if Schema.has db table then
      rows ("SELECT * FROM " ^ table ^ " WHERE " ^ span "created_at" ^ " ORDER BY created_at")
    else []
  in
  {
    page;
    shards = rows ("SELECT * FROM soul_shards WHERE " ^ span "updated_at" ^ " ORDER BY updated_at,id");
    revisions = created "soul_revisions";
    level_ups = created "soul_levels";
    attunements =
      rows
        ("SELECT id,last_attuned_at FROM souls WHERE " ^ span "last_attuned_at"
       ^ " ORDER BY last_attuned_at,id");
    newly_due;
    since;
    cursor;
  }
