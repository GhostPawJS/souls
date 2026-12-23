(* Any sequence of writes to traces, against a model made of plain lists. *)

open Souls_engine
module Gen = Hunt.Prop.Gen

(* {1 Calls} — few of everything, so that they meet *)

type record = { text : string; souls : (int * Trace.role) list; tags : string list; weight : float option; due : int option; before : int option; merged : int list }

type call =
  | Record of record
  | Record_all of record list
  | Revise of int * string option * float option option * int option option * int option option * int list option
  | Settle of int * Trace.state
  | Roll of int * string option * int option
  | Link of int * int * Trace.role
  | Unlink of int * int * Trace.role
  | Tag of int * string list
  | Untag of int * string list
  | Compact of bool
  | Retire of int
  | Awaken of int

(** Stored apart, as it is long. *)
let long = String.concat " " (List.init 60 (fun _ -> "chapter"))

let gen_call =
  Gen.(
    let soul = int_range 1 3 and trace = int_range 1 10 and role = oneof_list [ Trace.Owner; Counterpart; Subject ] in
    let text = oneof_list_weighted [ (4, "send the report"); (4, "call back"); (4, "50% off_\\"); (3, long); (1, " ") ] in
    let tags = list_size (int_range 0 2) (oneof_list [ "promise"; "Promise "; "work/big"; "" ]) in
    let weight = oneof_list_weighted [ (4, 0.); (4, 0.5); (4, 1.); (1, 2.) ] in
    let due = int_range (-5) 20 in
    let some one = option ~ratio:0.3 one in
    let record =
      map3
        (fun (text, tags) (first, souls) ((weight, due), (before, merged)) ->
          let souls = List.sort_uniq compare (first :: souls) in
          { text; souls; tags; weight; due; before; merged })
        (pair text tags)
        (pair (pair soul role) (list_size (int_range 0 1) (pair (int_range 1 4) role)))
        (pair (pair (option weight) (option due)) (pair (some trace) (list_size (oneof_list_weighted [ (4, 0); (1, 2) ]) trace)))
    in
    oneof_weighted
      [
        (7, map (fun input -> Record input) record);
        (1, map (fun inputs -> Record_all inputs) (list_size (int_range 0 3) record));
        ( 4,
          map3 (fun (id, text) (weight, due) (before, merged) -> Revise (id, text, weight, due, before, merged))
            (pair trace (option text))
            (pair (some (option weight)) (some (option due)))
            (pair (some (option trace)) (option ~ratio:0.2 (list_size (int_range 0 2) trace))) );
        (3, map2 (fun id state -> Settle (id, state)) trace (oneof_list_weighted [ (4, Trace.Done); (4, Dropped); (1, Open) ]));
        (3, map3 (fun id text due -> Roll (id, text, due)) trace (some text) (option due));
        (2, map3 (fun id soul role -> Link (id, soul, role)) trace (int_range 1 4) role);
        (3, map3 (fun id soul role -> Unlink (id, soul, role)) trace soul role);
        (1, map2 (fun id tags -> Tag (id, tags)) trace tags);
        (1, map2 (fun id tags -> Untag (id, tags)) trace tags);
        (1, map (fun dry -> Compact dry) bool);
        (1, map (fun id -> Retire id) soul);
        (1, map (fun id -> Awaken id) soul);
      ])

let show_call call =
  let open Hunt.Prop.Print in
  let id = string_of_int and texts = list string and role = Trace.role_name in
  let text value = if value = long then "long" else string value in
  let record { text = t; souls; tags; weight; due; before; merged } =
    String.concat " "
      [ text t; list (fun (soul, r) -> id soul ^ " " ^ role r) souls; texts tags; option float weight; option int due; option int before; list int merged ]
  in
  String.concat " "
    (match call with
    | Record input -> [ "record"; record input ]
    | Record_all inputs -> [ "record all"; list record inputs ]
    | Revise (trace, t, weight, due, before, merged) ->
        [ "revise"; id trace; option text t; option (option float) weight; option (option int) due; option (option int) before; option (list int) merged ]
    | Settle (trace, state) -> [ "settle"; id trace; Trace.state_name state ]
    | Roll (trace, t, due) -> [ "roll"; id trace; option text t; option int due ]
    | Link (trace, soul, r) -> [ "link"; id trace; id soul; role r ]
    | Unlink (trace, soul, r) -> [ "unlink"; id trace; id soul; role r ]
    | Tag (trace, tags) -> [ "tag"; id trace; texts tags ]
    | Untag (trace, tags) -> [ "untag"; id trace; texts tags ]
    | Compact dry -> [ "compact"; bool dry ]
    | Retire soul -> [ "retire"; id soul ]
    | Awaken soul -> [ "awaken"; id soul ])

(* {1 The model} *)

type trace = {
  id : int;
  text : string;
  state : Trace.state;
  weight : float option;
  created : float;
  updated : float;
  due : float option;
  settled : (float * string) option;
  before : int option;
  revision : int;
  merged : int list;
  souls : (int * Trace.role) list;
  tags : string list;
}

type store = {
  traces : trace list;
  dormant : int list;  (** souls *)
  history : (int * (string * trace)) list;  (** by trace, the latest first *)
}

exception Refused

let refuse_if condition = if condition then raise Refused
let time days = Sample.start +. (float_of_int days *. Sample.day)
let the_trace store id = match List.find_opt (fun t -> t.id = id) store.traces with Some t -> t | None -> raise Refused
let parents trace = Option.to_list trace.before @ trace.merged
let check_souls = List.iter (fun (soul, _) -> refuse_if (soul > 3))
let check_text text = refuse_if (String.trim text = "")
let check_weight = Option.iter (fun weight -> refuse_if (weight > 1.))

let tidy_tags tags =
  List.sort_uniq compare (List.filter (( <> ) "") (List.map (fun tag -> String.trim (String.lowercase_ascii tag)) tags))

(** Everything that led to a trace, itself included. *)
let rec origins store id = id :: List.concat_map (origins store) (parents (the_trace store id))

(** A trace takes the place of others that exist, that nothing else replaced, and that did not
    come from it. *)
let check_parents store ~id ids =
  refuse_if (List.length (List.sort_uniq compare ids) <> List.length ids);
  List.iter
    (fun parent ->
      ignore (the_trace store parent);
      refuse_if (List.exists (fun other -> other.id <> id && List.mem parent (parents other)) store.traces);
      refuse_if (List.mem id (origins store parent)))
    ids

(** The trace after a change, on record. *)
let keep store kind trace ~now =
  let trace = { trace with revision = trace.revision + 1; updated = now } in
  let traces = List.map (fun t -> if t.id = trace.id then trace else t) store.traces in
  ({ store with traces; history = (trace.id, (kind, trace)) :: store.history }, trace.id)

let record store (input : record) ~now =
  check_text input.text;
  check_souls input.souls;
  check_weight input.weight;
  let id = 1 + List.length store.traces in
  check_parents store ~id (Option.to_list input.before @ input.merged);
  let trace =
    {
      id;
      text = String.trim input.text;
      state = Open;
      weight = input.weight;
      created = now;
      updated = now;
      due = Option.map time input.due;
      settled = None;
      before = input.before;
      revision = 1;
      merged = List.sort compare input.merged;
      souls = List.sort compare input.souls;
      tags = tidy_tags input.tags;
    }
  in
  ({ store with traces = store.traces @ [ trace ]; history = (id, ("record", trace)) :: store.history }, id)

let settle store id state ~now =
  let trace = the_trace store id in
  refuse_if (state = Trace.Open || trace.state <> Open);
  keep store "settle" { trace with state; settled = Some (now, "because") } ~now

let model store call ~now =
  match call with
  | Record input -> record store input ~now
  | Record_all inputs ->
      (List.fold_left (fun store input -> fst (record store input ~now)) store inputs, List.length inputs)
  | Revise (id, text, weight, due, before, merged) ->
      let trace = the_trace store id in
      let before = Option.value before ~default:trace.before and merged = Option.value merged ~default:trace.merged in
      check_parents store ~id (Option.to_list before @ merged);
      Option.iter check_text text;
      let weight = Option.value weight ~default:trace.weight in
      check_weight weight;
      let due = Option.fold due ~none:trace.due ~some:(Option.map time) in
      let text = Option.fold text ~none:trace.text ~some:String.trim in
      keep store "revise" { trace with text; weight; due; before; merged = List.sort compare merged } ~now
  | Settle (id, state) -> settle store id state ~now
  | Roll (id, text, due) ->
      let trace = the_trace store id in
      check_parents store ~id:0 [ id ];
      let store, _ = settle store id Done ~now in
      let { souls; tags; weight; _ } = trace in
      record store { text = Option.value text ~default:trace.text; souls; tags; weight; due; before = Some id; merged = [] } ~now
  | Link (id, soul, role) ->
      let trace = the_trace store id in
      check_souls [ (soul, role) ];
      keep store "link" { trace with souls = List.sort_uniq compare ((soul, role) :: trace.souls) } ~now
  | Unlink (id, soul, role) ->
      let trace = the_trace store id in
      let souls = List.filter (( <> ) (soul, role)) trace.souls in
      refuse_if (souls = []);
      keep store "unlink" { trace with souls } ~now
  | Tag (id, tags) ->
      let trace = the_trace store id in
      keep store "tag" { trace with tags = List.sort_uniq compare (tidy_tags tags @ trace.tags) } ~now
  | Untag (id, tags) ->
      let trace = the_trace store id in
      let gone = tidy_tags tags in
      keep store "untag" { trace with tags = List.filter (fun tag -> not (List.mem tag gone)) trace.tags } ~now
  | Compact _ -> (store, List.length store.history)
  | Retire soul ->
      refuse_if (List.mem soul store.dormant);
      ({ store with dormant = soul :: store.dormant }, soul)
  | Awaken soul ->
      refuse_if (not (List.mem soul store.dormant));
      ({ store with dormant = List.filter (( <> ) soul) store.dormant }, soul)

(* {1 The engine} *)

let engine db call ~now =
  let context = Sample.at now in
  let input ({ text; souls; tags; weight; due; before; merged } : record) =
    { (Sample.trace text souls) with tags; weight; due_at = Option.map (fun days -> Moment.At (time days)) due; supersedes = before; merged_from = merged }
  in
  let edit = function None -> Trace_change.Keep | Some value -> Set value in
  match call with
  | Record record -> (Trace_change.record db (input record) context).id
  | Record_all records -> List.length (Trace_change.record_all db (List.map (fun record () -> (input record, context)) records))
  | Revise (id, text, weight, due, before, merged_from) ->
      let due_at = edit (Option.map (Option.map (fun days -> Moment.At (time days))) due) in
      (Trace_change.revise db id { text; due_at; weight = edit weight; supersedes = edit before; merged_from; reason = "because" } context).id
  | Settle (id, state) -> (Trace_change.settle db id { state; reason = "because"; at = None } context).id
  | Roll (id, text, due) ->
      let next = { (Sample.trace "" []) with due_at = Option.map (fun days -> Moment.At (time days)) due } in
      (Trace_change.roll ?text db id { state = Done; reason = "because"; at = None } next context).id
  | Link (id, soul, role) -> (Trace_change.link db id soul role context).id
  | Unlink (id, soul, role) -> (Trace_change.unlink db id soul role ~reason:"because" context).id
  | Tag (id, tags) -> (Trace_change.tag db id tags context).id
  | Untag (id, tags) -> (Trace_change.untag db id tags ~reason:"because" context).id
  | Compact dry_run -> (Trace_change.compact ~dry_run db).revisions
  | Retire soul -> (Soul.retire db soul ~now).id
  | Awaken soul -> (Soul.awaken db soul ~now ()).id

let of_engine (t : Trace.t) =
  {
    id = t.id; text = t.text; state = t.state; weight = t.weight; created = t.created_at; updated = t.updated_at; due = t.due_at;
    settled = (match (t.settled_at, t.settle_reason) with Some at, Some reason -> Some (at, reason) | _ -> None);
    before = t.supersedes; revision = t.revision; merged = t.merged_from;
    souls = List.map (fun (l : Trace.link) -> (l.soul_id, l.role)) t.souls;
    tags = t.tags;
  }

let stored db =
  if not (Schema.has_traces db) then []
  else List.map (fun id -> of_engine (Trace.get db id)) (Db.all db "SELECT id FROM soul_traces ORDER BY id" [] (fun row -> Db.int row 0))

(* {1 What must always hold} *)

let views_agree db store ~now =
  let check name holds = Hunt.Unit.check name holds in
  let ids (page : Trace_list.page) = List.map (fun (t : Trace.t) -> t.id) page.traces in
  let any = { Trace_list.any with context = Sample.at now; all = true } in
  let is_awake soul = not (List.mem soul store.dormant) in
  let is_head trace = not (List.exists (fun other -> List.mem trace.id (parents other)) store.traces) in
  let is_current trace = is_head trace && List.exists (fun (soul, _) -> is_awake soul) trace.souls in
  let latest = List.sort (fun a b -> compare (b.updated, b.id) (a.updated, a.id)) store.traces in
  let expected keep = List.filter_map (fun t -> if keep t then Some t.id else None) latest in
  let listed name options keep = check name (ids (Trace_list.list db { any with limit = None; all = true } ) = expected is_current && ids (Trace_list.list db options) = expected keep) in
  listed "all" { any with include_superseded = true; include_retired = true } (fun _ -> true);
  listed "of a soul" { any with soul_id = Some 1; role = Some Owner } (fun t -> is_current t && is_awake 1 && List.mem (1, Trace.Owner) t.souls);
  listed "open" { any with state = Some Open } (fun t -> is_current t && t.state = Open);
  listed "tagged" { any with tag = Some "Promise" } (fun t -> is_current t && List.mem "promise" t.tags);
  listed "tagged alike" { any with tag = Some "work/*" } (fun t -> is_current t && List.mem "work/big" t.tags);
  listed "not tagged" { any with exclude_tags = [ "promise" ] } (fun t -> is_current t && not (List.mem "promise" t.tags));
  listed "with a text" { any with text = Some "REPORT" } (fun t -> is_current t && Text.contains t.text "report");
  (* Pages, one after the other, hold everything once. *)
  let rec pages offset =
    let page = Trace_list.list db { any with all = false; limit = Some 2.; offset; soul_id = Some 1 } in
    ids page @ match page.next with Some next -> pages (float_of_int next) | None -> []
  in
  check "pages" (pages 0. = expected (fun t -> is_current t && is_awake 1 && List.exists (fun (soul, _) -> soul = 1) t.souls));
  let due = List.filter (fun t -> is_current t && t.state = Open && match t.due with Some due -> due <= now +. (3. *. Sample.day) | None -> false) store.traces in
  check "due" (ids (Trace_list.due db any) = List.map (fun t -> t.id) (List.sort (fun a b -> compare (a.due, a.id) (b.due, b.id)) due));
  let found query keep =
    check ("search " ^ query) (List.sort compare (ids (Trace_list.search db query any).page) = List.sort compare (expected (fun t -> is_current t && keep t)))
  in
  found "report" (fun t -> Text.contains t.text "report");
  found "chap*" (fun t -> t.text = long);
  found "because" (fun t -> t.settled <> None);
  List.iter
    (fun trace ->
      let history = Trace.history db trace.id in
      let own = List.rev (List.filter_map (fun (id, entry) -> if id = trace.id then Some entry else None) store.history) in
      check "history"
        (List.map
           (fun (r : Trace.revision) ->
             let get = Json.get r.snapshot in
             (r.kind, r.number, r.created_at, Json.to_text (get "text"), Json.to_text (get "state"), List.map Json.to_text (Json.items (get "tags"))))
           history
        = List.map (fun (kind, (t : trace)) -> (kind, t.revision, t.updated, t.text, Trace.state_name t.state, t.tags)) own);
      let rec head id = match List.find_opt (fun other -> List.mem id (parents other)) store.traces with Some next -> head next.id | None -> id in
      check "chain"
        (List.sort compare (List.map (fun (t : Trace.t) -> t.id) (Trace_report.chain db trace.id).traces)
        = List.sort compare (origins store (head trace.id))))
    store.traces;
  true

let run calls =
  Sample.with_db (fun db ->
      List.iter (fun name -> ignore (Sample.soul db name)) [ "Fox"; "Owl"; "Elk" ];
      let step (store, index) call =
        let now = Sample.start +. (float_of_int index *. 0.4 *. Sample.day) in
        let store, expected = match model store call ~now with next, answer -> (next, Some answer) | exception Refused -> (store, None) in
        let got = match engine db call ~now with answer -> Some answer | exception Fault.Souls _ -> None in
        Hunt.Unit.check_eq "the answer" ~expected ~got;
        Hunt.Unit.check_eq "what is stored" ~expected:store.traces ~got:(stored db);
        (store, index + 1)
      in
      let store, index = List.fold_left step ({ traces = []; dormant = []; history = [] }, 0) calls in
      Sample.is_sound db && views_agree db store ~now:(Sample.start +. (float_of_int index *. 0.4 *. Sample.day)))

let furnished =
  let record ?due ?(tags = []) ?(souls = [ (1, Trace.Owner) ]) text = Record { text; souls; tags; weight = None; due; before = None; merged = [] } in
  [
    record "send the report" ~due:2 ~tags:[ "promise" ];
    record "call back" ~due:9 ~souls:[ (1, Owner); (2, Counterpart) ];
    record long ~souls:[ (2, Owner) ] ~tags:[ "work/big" ];
    record "50% off_\\" ~souls:[ (3, Subject) ];
  ]

let%prop "any calls leave the traces that the model says [budget 20s: a database and up to 45 writes, 300 times]" =
  Hunt.Prop.forall ~count:300
    ~print:(fun calls -> String.concat "\n" (List.map show_call calls))
    Gen.(list_size (int_range 1 40) gen_call)
    (fun calls -> run (furnished @ calls))

let%test_unit "pages do not repeat traces with several souls, roles and tags [budget 2s: 200 traces]" =
  Sample.with_db (fun db ->
      List.iter (fun name -> ignore (Sample.soul db name)) [ "Fox"; "Owl" ];
      let souls = [ (1, Trace.Owner); (1, Subject); (2, Counterpart); (2, Subject) ] in
      Db.transaction db (fun () ->
          for index = 1 to 200 do
            let input = { (Sample.trace "send it" souls) with tags = [ "work/a"; "work/b" ] } in
            ignore (Trace_change.record db input (Sample.at (Sample.start +. float_of_int index)))
          done);
      let paged name options =
        let rec pages offset =
          let page = Trace_list.list db { options with Trace_list.limit = Some 7.; offset } in
          List.map (fun (t : Trace.t) -> t.id) page.traces
          @ match page.next with Some next -> pages (float_of_int next) | None -> []
        in
        Hunt.Unit.check_eq name ~expected:(List.init 200 (fun index -> 200 - index)) ~got:(pages 0.)
      in
      paged "all" Trace_list.any;
      paged "of a soul" { Trace_list.any with soul_id = Some 1 };
      paged "of a soul, dormant ones too" { Trace_list.any with soul_id = Some 1; include_retired = true };
      paged "by prefix" { Trace_list.any with tag = Some "work/*" };
      paged "by prefix, dormant ones too" { Trace_list.any with tag = Some "work/*"; include_retired = true })
