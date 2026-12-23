open Souls_engine

type t = Db.t

type error = Fault.code =
  | Conflict
  | Not_found
  | State
  | Validation
  | Ether
  | Ether_fetch
  | Ether_not_found
  | Ether_parse
  | Usage

exception Error = Fault.Souls
exception Storage = Fault.Storage
exception Refused = Fault.Other

type time = Moment.t = At of float | Said of string
type json = Json.t

let given now = match now with Some now -> now | None -> Clock.now ()

(* {1 Databases} *)

let open_ path = (Opening.open_ ~is_quiet:true path).db
let close db = if Db.is_open db then Db.close db

let with_open path run =
  let db = open_ path in
  Fun.protect ~finally:(fun () -> close db) (fun () -> run db)

let transaction = Db.transaction

(* {1 Values} *)

let json_to_string = Json.print

let json_of_string text =
  match Json.parse text with json -> json | exception error when Fault.is_own error -> raise (Refused "Invalid JSON")

(* {1 Identities} *)

module Soul = struct
  include Soul

  let create db ?now ?slug ?external_id ~name ~essence ~description () =
    create db { name; essence; description; slug; external_id } ~now:(given now)

  let dormant = list_dormant
  let retire db ?now id = retire db id ~now:(given now)
  let awaken db ?now ?name id = awaken db id ?name ~now:(given now) ()
  let stamp_attuned db ?now id = stamp_attuned db id ~now:(given now)
  let render db id = Publication.render db id Publication.plain
end

module Trait = struct
  include Trait

  let list db ?status ?generation soul_id = list ?status ?generation db soul_id
  let revert db ?now id = revert db id ~now:(given now)
  let reactivate db ?now ?strict ?limit id = reactivate ?strict ?limit db id ~now:(given now)
end

module Trace = struct
  include Trace
  include Trace_list

  include (
    Trace_report :
      module type of struct
        include Trace_report
      end
      with type changes := Trace_report.changes)

  type settlement = Trace_change.settlement = { state : state; reason : string; at : time option }

  type input = Trace_change.input = {
    text : string;
    souls : (int * role) list;
    tags : string list;
    weight : float option;
    created_at : time option;
    updated_at : time option;
    due_at : time option;
    supersedes : int option;
    merged_from : int list;
    reason : string option;
    settlement : settlement option;
    is_import : bool;
  }

  let plain text souls =
    {
      text;
      souls;
      tags = [];
      weight = None;
      created_at = None;
      updated_at = None;
      due_at = None;
      supersedes = None;
      merged_from = [];
      reason = None;
      settlement = None;
      is_import = false;
    }

  type 'a edit = 'a Trace_change.edit = Keep | Set of 'a

  type changes = Trace_change.revision = {
    text : string option;
    due_at : time option edit;
    weight : float option edit;
    supersedes : int option edit;
    merged_from : int list option;
    reason : string;
  }

  type compaction = Trace_change.compaction = {
    bytes_before : int;
    bytes_after : int;
    revisions : int;
  }

  type context = Moment.context = { now : time option; tz : string option }

  let record db ?now ?tz input = Trace_change.record db input { now; tz }

  let record_all db ?now ?tz inputs =
    Trace_change.record_all db (List.map (fun input () -> (input, { now; tz })) inputs)

  let revise db ?now ?tz id changes = Trace_change.revise db id changes { now; tz }
  let settle db ?now ?tz id settlement = Trace_change.settle db id settlement { now; tz }

  let roll db ?now ?tz ?text ?due_at id settlement =
    Trace_change.roll ?text db id settlement { (plain "" []) with due_at } { now; tz }

  let link db ?now ?reason id ~soul_id role =
    Trace_change.link ?reason db id soul_id role { now; tz = None }

  let unlink db ?now ~reason id ~soul_id role =
    Trace_change.unlink db id soul_id role ~reason { now; tz = None }

  let tag db ?now ?reason id tags = Trace_change.tag ?reason db id tags { now; tz = None }
  let untag db ?now ~reason id tags = Trace_change.untag db id tags ~reason { now; tz = None }
  let cite db ?now ?reason id ~shard_id = Trace_change.cite ?reason db ~shard_id id { now; tz = None }
  let compact db ?dry_run ?vacuum () = Trace_change.compact ?dry_run ?vacuum db

  type changed = Trace_report.changes = {
    page : page;
    shards : json list;
    revisions : json list;
    level_ups : json list;
    attunements : json list;
    newly_due : t list;
    since : float;
    cursor : float;
  }
end

module Readiness = struct
  include Readiness

  let check db ?(options = defaults) id = check db id options
  let ready_souls db ?(options = defaults) () = ready_souls db options
end

module Shard = struct
  include Shard

  type input = Drop.input = {
    content : string;
    source : string;
    soul_ids : int list;
    tags : string list;
    is_sealed : bool;
    occurred_at : time option;
    tz : string option;
    idempotency_key : string option;
    ref_ : string option;
    trace_ids : int list;
    now : float option;
  }

  type dropped = Drop.result = { shard : t; triggers : int list; is_duplicate : bool }
  type status = filter = Pending | Sealed | Faded | All

  let drop db ?now ?occurred_at ?tz ?(tags = []) ?(sealed = false) ?idempotency_key ?reference
      ?(trace_ids = []) ?(readiness = Readiness.defaults) ~source ~soul_ids content =
    Drop.one db
      {
        content;
        source;
        soul_ids;
        tags;
        is_sealed = sealed;
        occurred_at;
        tz;
        idempotency_key;
        ref_ = reference;
        trace_ids;
        now;
      }
      readiness

  let drop_all db ?(readiness = Readiness.defaults) inputs = Drop.many db inputs readiness
  let search db ?now ?(options = any) query = list ~query db options ~now:(given now)
  let search_page db ?now ?(options = any) query = page ~query db options ~now:(given now)
  let list db ?now options = list db options ~now:(given now)
  let page db ?now options = page db options ~now:(given now)
  let by_source db ?soul_id () = by_source ?soul_id db
  let by_tag db ?soul_id () = by_tag ?soul_id db
  let cite db ?now id ~trait_id = cite db id ~trait_id ~now:(given now)
  let withdraw db ?now ?reason ?by id = withdraw ?reason ?by db id ~now:(given now)
  let reveal db ?now ids = reveal db ids ~now:(given now)
end

module Evidence = struct
  include Evidence

  let report db ?now ?(options = defaults) id = report db id options ~now:(given now)
  let markdown db ?now ?(options = defaults) id = markdown (report db ?now ~options id) options
end

module Revision = struct
  include Revision

  let history db ?soul_id ?trait_id ?limit () = history ?soul_id ?trait_id ?limit db
end

module Refinement = struct
  include Refine

  let evidence ?now ?(evidence = []) ?reason ?operator ?strict () =
    { shard_ids = evidence; operator; reason; strict; check = { Readiness.defaults with now } }

  let add_trait db ?now ?evidence:ids ?reason ?operator ?strict ?limit soul_id ~principle ~provenance =
    add_trait ?limit db soul_id ~principle ~provenance
      (evidence ?now ?evidence:ids ?reason ?operator ?strict ())

  let revise_trait db ?now ?evidence:ids ?reason ?operator ?principle ?provenance id =
    revise_trait ?principle ?provenance db id
      (cause (evidence ?evidence:ids ?reason ?operator ()))
      ~now:(given now)

  let nothing =
    { name = None; essence = None; description = None; slug = Keep; external_id = Keep }

  let update_soul db ?now ?evidence:ids ?reason ?operator ?strict id changes =
    update db id changes (evidence ?now ?evidence:ids ?reason ?operator ?strict ())
end

module Level = struct
  include Level

  let validate db ?strict ?limit id plan = validate ?strict ?limit db id plan

  let up db ?(readiness = Readiness.defaults) ?strict ?limit id plan =
    up ?strict ?limit db id plan readiness

  let revert db ?now id = revert db id ~now:(given now)
end

module Profile = struct
  include Profile

  let read db ?trait_limit ?(readiness = Readiness.defaults) id = read ?trait_limit db id readiness
end

module Publication = struct
  include Publication

  let marker = "souls"
  let alone = { into = None; marker; budget = None; expected_hash = None }
  let render db ?(options = plain) id = render db id options
  let prepare db ?(options = plain) id target = prepare db id options target
  let publish db ?(options = plain) id target = publish db id options target
  let compare db ?(marker = marker) id text = compare db id text ~marker
end

module Maintenance = struct
  include Maintenance

  let run db ?threshold ?(readiness = Readiness.defaults) () = run ?threshold db readiness
  let review_no_change db ?now ?reason id = review_no_change ?reason db id ~now:(given now)
end

module Config = struct
  include Config

  let list = all
end

module Tool = struct
  let list = List.map (fun (tool : Tool.t) -> (tool.name, tool.description, tool.schema.json)) Tools.all

  let call db name input =
    match Tools.find name with
    | Some tool -> Tool.to_json (tool.run db input)
    | None -> Fault.raise_ Not_found ("Unknown tool: " ^ name)
end

module Ether = struct
  include Ether

  let count db ?source_id () = count ?source_id db

  let manifest db ?now ?name ?description ?slug (entry : entry) =
    manifest ?name ?description ?slug db ~entry_name:entry.name ~entry_description:entry.description
      ~content:entry.content
      ~now:(given now)
  let search db ?source_id ?category ?limit query = search ?source_id ?category ?limit db query

  type 'a task = 'a Task.t

  type refreshed = Ether_refresh.result = {
    source_id : string;
    entries_written : int;
    is_skipped : bool;
    duration : float;
  }

  let refresh db ?timeout id = Ether_refresh.source ?timeout db id
  let refresh_all db ?timeout () = Ether_refresh.all ?timeout db
end
