(** Identities for agents that grow from evidence. A soul is an essence and a few traits; shards are
    what was observed about it; traits change only where shards back them, and every change can be
    looked up and undone. Traces hold promises and other open matters.

    {[
      Souls.with_open "souls.db" (fun db ->
          let soul =
            Souls.Soul.create db ~name:"Reviewer" ~essence:"Reads intent before details."
              ~description:"Reviews code" ()
          in
          let { Souls.Shard.shard; _ } =
            Souls.Shard.drop db ~source:"chat" ~soul_ids:[ soul.id ] "Asked why before suggesting how"
          in
          ignore
            (Souls.Refinement.add_trait db soul.id ~evidence:[ shard.id ]
               ~principle:"Ask why first" ~provenance:"Several reviews");
          print_endline (Souls.Soul.render db soul.id))
    ]}

    The same engine is behind the [ghostpaw-souls] command line and npm package, and all of them may
    use a database at the same time. Times are milliseconds since 1970; [now] defaults to the clock.
    Every function may raise the exceptions below. An exception from a signal handler, such as a
    timeout, undoes the write it interrupts and leaves the connection as usable as before. Define an
    exception of your own for that: [Failure], [Not_found] and the other predefined ones can be
    mistaken for errors of OCaml. *)

(** {1 Databases} *)

(** A connection. It may move between domains and threads, but serves one of them at a time. Every
    domain or thread that works at the same time needs its own. *)
type t

type db := t

(** Opens a database for reading and writing. Creates the file and its folder, and brings the schema
    of an older one up to date. [":memory:"] is a private database. Writes wait up to five seconds
    for other processes, or as long as [GHOSTPAW_SOULS_BUSY_TIMEOUT] says. *)
val open_ : string -> t

(** Nothing happens if it is closed already. *)
val close : t -> unit

(** Closes the database whatever happens. *)
val with_open : string -> (t -> 'a) -> 'a

(** All or nothing: an exception undoes every write made meanwhile. Transactions nest. *)
val transaction : t -> (unit -> 'a) -> 'a

(** {1 Errors} *)

type error = Souls_engine.Fault.code =
  | Conflict
  | Not_found
  | State
  | Validation
  | Ether  (** the catalogue of prompts, as the next three *)
  | Ether_fetch
  | Ether_not_found
  | Ether_parse
  | Usage  (** a path or setting that cannot be used *)

exception Error of error * string

(** SQLite failed: its extended result code and message. *)
exception Storage of int * string

(** Anything else that cannot be done, such as using a closed database. *)
exception Refused of string

(** {1 Values} *)

(** A moment, or words for one, such as ["tomorrow"], ["+3d"] or ["2026-11-10T09:00"]. *)
type time = Souls_engine.Moment.t = At of float | Said of string

type json = Souls_engine.Json.t

val json_to_string : json -> string

(** Raises {!Refused} for what is no JSON. *)
val json_of_string : string -> json

(** {1 Identities} *)

(** Who an agent is. *)
module Soul : sig
  type t = Souls_engine.Soul.t = {
    id : int;
    external_id : string option;
    name : string;
    slug : string option;
    essence : string;
    description : string;
    level : int;
    created_at : float;
    updated_at : float;
    deleted_at : float option;  (** since when it is dormant *)
    last_attuned_at : float option;
  }

  val create :
    db ->
    ?now:float ->
    ?slug:string ->
    ?external_id:string ->
    name:string ->
    essence:string ->
    description:string ->
    unit ->
    t

  val find : db -> int -> t option
  val by_name : db -> string -> t option
  val by_external_id : db -> string -> t option

  (** The id behind a number, [ext:] reference, slug or name. *)
  val resolve : db -> string -> int

  (** By name. *)
  val list : db -> t list

  val dormant : db -> t list

  (** Puts a soul to rest; {!awaken} brings it back, under a new name if the old one is taken. *)
  val retire : db -> ?now:float -> int -> t

  val awaken : db -> ?now:float -> ?name:string -> int -> t

  (** Notes that the soul was looked after. *)
  val stamp_attuned : db -> ?now:float -> int -> t

  (** The prompt: name, description, essence and traits. See {!Publication} for more. *)
  val render : db -> int -> string
end

(** What a soul holds to. *)
module Trait : sig
  type status = Souls_engine.Trait.status = Active | Consolidated | Promoted | Reverted

  type t = Souls_engine.Trait.t = {
    id : int;
    soul_id : int;
    principle : string;
    provenance : string;
    generation : int;  (** the level of the soul it belongs to *)
    status : status;
    merged_into : int option;
    created_at : float;
    updated_at : float;
  }

  val find : db -> int -> t option

  (** The traits of a soul. *)
  val list : db -> ?status:status -> ?generation:int -> int -> t list

  val count_active : db -> int -> int
  val revert : db -> ?now:float -> int -> t

  (** Also gives warnings, which strict stores raise instead. *)
  val reactivate : db -> ?now:float -> ?strict:bool -> ?limit:float -> int -> t * string list
end

(** Promises and other matters that stay open until they are settled. *)
module Trace : sig
  type state = Souls_engine.Trace.state = Open | Done | Dropped

  type role = Souls_engine.Trace.role = Owner | Counterpart | Subject

  type link = Souls_engine.Trace.link = {
    soul_id : int;
    name : string;
    slug : string option;
    role : role;
    linked_at : float;
  }

  type t = Souls_engine.Trace.t = {
    id : int;
    text : string;
    state : state;
    weight : float option;
    created_at : float;
    updated_at : float;
    due_at : float option;
    settled_at : float option;
    settle_reason : string option;
    supersedes : int option;
    revision : int;
    merged_from : int list;
    souls : link list;
    tags : string list;
  }

  (** {2 Writing} *)

  type settlement = Souls_engine.Trace_change.settlement = { state : state; reason : string; at : time option }

  type input = Souls_engine.Trace_change.input = {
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
    is_import : bool;  (** keeps the times of another system *)
  }

  (** An open trace with nothing but a text and its souls. *)
  val plain : string -> (int * role) list -> input

  val record : db -> ?now:time -> ?tz:string -> input -> t

  (** All or none. *)
  val record_all : db -> ?now:time -> ?tz:string -> input list -> t list

  type 'a edit = 'a Souls_engine.Trace_change.edit = Keep | Set of 'a

  type changes = Souls_engine.Trace_change.revision = {
    text : string option;
    due_at : time option edit;
    weight : float option edit;
    supersedes : int option edit;
    merged_from : int list option;
    reason : string;
  }

  val revise : db -> ?now:time -> ?tz:string -> int -> changes -> t
  val settle : db -> ?now:time -> ?tz:string -> int -> settlement -> t

  (** Settles a trace and records the next one in its place, with the same souls, tags and weight,
      and the same text unless another is given. Without [due_at] the next one is not due. *)
  val roll : db -> ?now:time -> ?tz:string -> ?text:string -> ?due_at:time -> int -> settlement -> t

  val link : db -> ?now:time -> ?reason:string -> int -> soul_id:int -> role -> t
  val unlink : db -> ?now:time -> reason:string -> int -> soul_id:int -> role -> t
  val tag : db -> ?now:time -> ?reason:string -> int -> string list -> t
  val untag : db -> ?now:time -> reason:string -> int -> string list -> t

  (** Notes that a shard is evidence for a trace. *)
  val cite : db -> ?now:time -> ?reason:string -> int -> shard_id:int -> t

  type compaction = Souls_engine.Trace_change.compaction = { bytes_before : int; bytes_after : int; revisions : int }

  (** Stores long texts of the history once. [vacuum] gives the space back to the disk. *)
  val compact : db -> ?dry_run:bool -> ?vacuum:bool -> unit -> compaction

  (** {2 Reading} *)

  type context = Souls_engine.Moment.context = { now : time option; tz : string option }

  type options = Souls_engine.Trace_list.options = {
    context : context;
    soul_id : int option;
    role : role option;
    state : state option;
    tag : string option;  (** with a star at the end, a prefix *)
    tag_prefix : string option;
    tags : string list;
    exclude_tags : string list;
    due_before : time option;
    text : string option;  (** has to occur in the text *)
    include_superseded : bool;
    include_retired : bool;
    limit : float option;
    offset : float;
    all : bool;
  }

  (** No condition at all. *)
  val any : options

  type page = Souls_engine.Trace_list.page = { traces : t list; total : int; next : int option }

  type found = Souls_engine.Trace_list.found = { page : page; ranks : float option list; by_words : bool }

  val find : db -> int -> t option
  val list : db -> options -> page
  val search : db -> string -> options -> found

  (** What is overdue or due [within] milliseconds, three days if not given. *)
  val due : db -> ?within:float -> options -> page

  type revision = Souls_engine.Trace.revision = {
    id : int;
    trace_id : int;
    number : int;
    kind : string;
    snapshot : json;
    reason : string option;
    created_at : float;
  }

  val history : db -> int -> revision list

  type chain = Souls_engine.Trace_report.chain = { traces : t list; certainty : float option }

  (** A trace with everything it superseded or was merged from. *)
  val chain : db -> int -> chain

  type settled = Souls_engine.Trace_report.settled = { finished : int; dropped : int; overdue : int; rate : float option }

  type overdue = Souls_engine.Trace_report.overdue = {
    soul_id : int;
    count : int;
    owner : int;
    counterpart : int;
    subject : int;
  }

  type stats = Souls_engine.Trace_report.stats = {
    overdue_owned : (int * int) list;  (** souls that own overdue traces, and how many *)
    overdue_linked : overdue list;
    settled : settled;  (** between the two souls asked for *)
    settled_promises : settled;  (** the same for traces tagged [promise] *)
    heads_total : int;
    chains : (int * float) list;  (** heads and their certainty *)
    weights_total : int;
    weights : (int * float) list;  (** traces and their weight after decay *)
  }

  (** [half_life] is in days, 30 if not given. *)
  val stats : db -> ?with_soul_id:int -> ?half_life:float -> options -> stats

  type changed = Souls_engine.Trace_report.changes = {
    page : page;
    shards : json list;
    revisions : json list;
    level_ups : json list;
    attunements : json list;
    newly_due : t list;
    since : float;
    cursor : float;  (** up to when; where to go on next time *)
  }

  (** Everything that happened in the store since a time. *)
  val changed_since : db -> time -> options -> changed
end

(** Whether there is enough evidence to refine a soul. *)
module Readiness : sig
  type options = Souls_engine.Readiness.options = {
    readiness : string option;  (** [converged] or [legacy] *)
    min_cluster_size : float;
    min_source_diversity : float;
    min_spread_days : float;
    threshold : float;  (** pending shards needed to look any closer *)
    cluster_threshold : float;
    expiry_days : float;
    now : float option;
  }

  val defaults : options

  type convergence = Souls_engine.Readiness.convergence = {
    converged : int;  (** clusters that are large enough and span at least two sources *)
    largest : int;
    trace_backed : int;
  }

  type t = Souls_engine.Readiness.t = {
    is_ready : bool;
    reason : string option;
    pending : int;
    source_diversity : int;
    age_spread_days : float;
    clusters : int;
    priority : float;
    convergence : convergence option;  (** not looked for in the legacy mode *)
  }

  (** Nothing for a soul that is not there or dormant. *)
  val check : db -> ?options:options -> int -> t option

  (** All souls that are ready, the most urgent first. *)
  val ready_souls : db -> ?options:options -> unit -> (int * t) list
end

(** What was observed. *)
module Shard : sig
  type t = Souls_engine.Shard.t = {
    id : int;
    withdrawn_at : float option;
    withdrawal_reason : string option;
    superseded_by : int option;
    inserted_at : float option;
    occurred_at : float option;
    idempotency_key : string option;
    ref_ : string option;
    content : string;
    source : string;
    is_faded : bool;
    is_sealed : bool;
    soul_ids : int list;
    trait_ids : int list;
    tags : string list;
    created_at : float;
    updated_at : float;
  }

  type input = Souls_engine.Drop.input = {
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

  type dropped = Souls_engine.Drop.result = {
    shard : t;
    triggers : int list;  (** souls that are ready to be refined now *)
    is_duplicate : bool;
  }

  val drop :
    db ->
    ?now:float ->
    ?occurred_at:time ->
    ?tz:string ->
    ?tags:string list ->
    ?sealed:bool ->
    ?idempotency_key:string ->
    ?reference:string ->
    ?trace_ids:int list ->
    ?readiness:Readiness.options ->
    source:string ->
    soul_ids:int list ->
    string ->
    dropped

  (** All or none; also gives the souls that are ready to be refined now. *)
  val drop_all : db -> ?readiness:Readiness.options -> input list -> dropped list * int list

  type status = Souls_engine.Shard.filter = Pending | Sealed | Faded | All

  type options = Souls_engine.Shard.options = {
    status : status option;
    soul_id : int option;
    source : string option;
    tags : string list;
    expiry_days : float option;
    limit : float;
    offset : float;
  }

  (** Pending shards of anyone. *)
  val any : options

  type page = Souls_engine.Shard.page = { items : t list; total : int; has_more : bool }

  val find : db -> int -> t option
  val list : db -> ?now:float -> options -> t list
  val page : db -> ?now:float -> options -> page

  (** Finds shards by their words, best first. *)
  val search : db -> ?now:float -> ?options:options -> string -> t list

  val search_page : db -> ?now:float -> ?options:options -> string -> page
  val pending_count : db -> int -> int
  val by_source : db -> ?soul_id:int -> unit -> (string * int) list
  val by_tag : db -> ?soul_id:int -> unit -> (string * int) list

  (** Souls and how many pending shards they have. *)
  val by_soul : db -> (int * int) list

  (** Makes a shard evidence of a trait. *)
  val cite : db -> ?now:float -> int -> trait_id:int -> unit

  (** Takes a shard back for good, for a better one if [by] names it. *)
  val withdraw : db -> ?now:float -> ?reason:string -> ?by:int -> int -> t

  (** Opens sealed shards. *)
  val reveal : db -> ?now:float -> int list -> t list
end

(** What the shards of a soul say. *)
module Evidence : sig
  type alignment = Souls_engine.Evidence.alignment = Novel | Reinforcing of { trait_id : int; similarity : float }

  type cluster = Souls_engine.Evidence.cluster = {
    members : Shard.t list;
    size : int;  (** how many there are, shown or not *)
    weight : float;
    source_diversity : int;
    freshness : float;
    alignment : alignment;
    shared_with : (int * int) list;  (** other souls, and how many of the shards are theirs too *)
  }

  type signal = Souls_engine.Evidence.signal = {
    trait_id : int;
    principle : string;
    tenure : float;  (** its share of the life of the soul *)
    citations : int;
    density : float;  (** citations a day *)
    redundancy : float;  (** its likeness to the essence *)
    is_stale : bool;
    survived : int;  (** level-ups *)
  }

  type tension = Souls_engine.Evidence.tension = { trait_a : int; trait_b : int; principle_a : string; principle_b : string }

  type suggestion = Souls_engine.Evidence.suggestion = { trait_ids : int list; principles : string list; similarity : float }

  type candidate = Souls_engine.Evidence.candidate = { trait_id : int; principle : string; score : float }

  type report = Souls_engine.Evidence.report = {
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

  type options = Souls_engine.Evidence.options = {
    query : string option;
    tags : string list;
    expiry_days : float option;
    stale_days : float option;
    cluster_threshold : float option;
    negations : string list;
    shown_members : float;  (** of each cluster *)
    is_full : bool;
  }

  val defaults : options
  val report : db -> ?now:float -> ?options:options -> int -> report

  (** The report as Markdown, as language models read it best. *)
  val markdown : db -> ?now:float -> ?options:options -> int -> string
end

(** What changed, when and why. *)
module Revision : sig
  type entity = Souls_engine.Revision.entity = Trait | Essence

  type t = Souls_engine.Revision.t = {
    id : int;
    entity : entity;
    entity_id : int;
    soul_id : int;
    old_text : string option;
    new_text : string;
    reason : string option;
    operator : string option;
    created_at : float;
    shard_ids : int list;
    trace_ids : int list;
  }

  (** Newest first. [limit] defaults to 100. *)
  val history : db -> ?soul_id:int -> ?trait_id:int -> ?limit:float -> unit -> t list
end

(** Changing souls. Where [evidence] names shards, they are cited; strict stores demand them, and give
    everyone else a warning instead. *)
module Refinement : sig
  val add_trait :
    db ->
    ?now:float ->
    ?evidence:int list ->
    ?reason:string ->
    ?operator:string ->
    ?strict:bool ->
    ?limit:float ->
    int ->
    principle:string ->
    provenance:string ->
    Trait.t * string list

  val revise_trait :
    db ->
    ?now:float ->
    ?evidence:int list ->
    ?reason:string ->
    ?operator:string ->
    ?principle:string ->
    ?provenance:string ->
    int ->
    Trait.t

  type 'a edit = 'a Souls_engine.Refine.edit = Keep | Set of 'a

  type changes = Souls_engine.Refine.changes = {
    name : string option;
    essence : string option;
    description : string option;
    slug : string option edit;
    external_id : string option edit;
  }

  (** Changes nothing by itself. *)
  val nothing : changes

  val update_soul :
    db ->
    ?now:float ->
    ?evidence:int list ->
    ?reason:string ->
    ?operator:string ->
    ?strict:bool ->
    int ->
    changes ->
    Soul.t * string list
end

(** Levelling up: traits grow into the essence, and into each other. *)
module Level : sig
  type group = Souls_engine.Level.group = { sources : int list; principle : string; provenance : string }

  type plan = Souls_engine.Level.plan = {
    essence : string;
    consolidations : group list;
    promoted : int list;
    carried : int list;
  }

  type verdict = Souls_engine.Level.verdict = {
    missing : int list;  (** active traits that the plan forgets *)
    duplicate : int list;
    invalid : int list;  (** traits that are not active *)
    is_valid : bool;
    errors : string list;
    warnings : string list;
    backed : (int * int) list option;  (** carried traits, and how many of their shards are backed by traces *)
  }

  type t = Souls_engine.Level.t = {
    id : int;
    soul_id : int;
    level : int;
    essence_before : string;
    essence_after : string;
    consolidated : int list;
    promoted : int list;
    carried : int list;
    merged : int list;
    created_at : float;
  }

  val validate : db -> ?strict:bool -> ?limit:float -> int -> plan -> verdict

  (** Also gives warnings. *)
  val up :
    db -> ?readiness:Readiness.options -> ?strict:bool -> ?limit:float -> int -> plan -> t * string list

  (** Undoes the last one. *)
  val revert : db -> ?now:float -> int -> unit

  val history : db -> int -> t list
end

(** A soul at a glance. *)
module Profile : sig
  type t = Souls_engine.Profile.t = {
    soul : Soul.t;
    traits : Trait.t list;  (** active ones *)
    trait_limit : float;
    is_full : bool;
    pending : int;
    is_ready : bool;
    check : Readiness.t option;
    freshness : float;  (** share of traits touched within the last 90 days *)
    headroom : float;  (** share of the limit that is free *)
    evidence_ratio : float;
    health : float;  (** the product of the three *)
  }

  val read : db -> ?trait_limit:float -> ?readiness:Readiness.options -> int -> t
end

(** Souls as text, on their own or between markers in a file. *)
module Publication : sig
  type order = Souls_engine.Publication.order = Citations | Density  (** citations a day *)

  type commitments = Souls_engine.Publication.commitments = Open | Due

  type options = Souls_engine.Publication.options = {
    order : order;
    include_provenance : bool;
    commitments : commitments option;
    now : float option;
  }

  val plain : options

  val render : db -> ?options:options -> int -> string

  type target = Souls_engine.Publication.target = {
    into : string option;
    marker : string;
    budget : float option;  (** UTF-16 units that the whole file may have *)
    expected_hash : string option;  (** of the file as the caller knows it, or [none] *)
  }

  (** On its own, between markers named [souls]. *)
  val alone : target

  type rendered = Souls_engine.Publication.rendered = {
    text : string;
    block : string;
    current : string;
    exists : bool;
    left_out : int list;  (** traits *)
    cut_off : float;  (** UTF-16 units of the essence *)
  }

  type published = Souls_engine.Publication.published = { rendered : rendered; file_hash : string; block_hash : string }

  (** The text as it would be published. *)
  val prepare : db -> ?options:options -> int -> target -> rendered

  (** Replaces the file in one step, or leaves it as it was. *)
  val publish : db -> ?options:options -> int -> target -> published

  type difference = Souls_engine.Publication.difference = {
    is_same : bool;
    has_markers : bool;
    added : string list;
    removed : string list;
    lines : string list;  (** both, marked with a sign *)
  }

  (** Compares a soul with a text that was published before. *)
  val compare : db -> ?marker:string -> int -> string -> difference
end

(** Regular care. *)
module Maintenance : sig
  type result = Souls_engine.Maintenance.result = { faded : int; ready : (int * Readiness.t) list }

  (** Fades shards that were cited often enough, and tells which souls are ready to be refined. *)
  val run : db -> ?threshold:float -> ?readiness:Readiness.options -> unit -> result

  type review = Souls_engine.Maintenance.review = { id : int; soul_id : int; reason : string option; created_at : float }

  (** Notes that someone looked and found nothing to change. *)
  val review_no_change : db -> ?now:float -> ?reason:string -> int -> review

  val reviews : db -> int -> review list
end

(** Settings of a store: [strict] ([true] or [false]) and [readiness] ([converged] or [legacy]). *)
module Config : sig
  val list : db -> (string * string) list
  val get : db -> string -> string option
  val set : db -> string -> string -> unit
end

(** What agents call, as in the MCP server. *)
module Tool : sig
  (** Name, description and JSON Schema of the input. *)
  val list : (string * string * json) list

  (** The answer of a tool, failures included. Raises {!Error} for a tool that does not exist. *)
  val call : db -> string -> json -> json
end

(** A catalogue of prompts by others, in a database of its own.

    What needs the network is described as a [task], which [Souls_http.run] of the library
    [ghostpaw-souls.http] carries out. *)
module Ether : sig
  type source = Souls_engine.Ether.source = {
    id : string;
    kind : string;
    url : string;
    label : string;
    etag : string option;
    last_fetched_at : float option;
    entry_count : int;
  }

  type entry = Souls_engine.Ether.entry = {
    id : int;
    source_id : string;
    external_id : string;
    name : string;
    description : string;
    content : string;
    category : string option;
    tags : string list;
    metadata : json;  (** or null *)
    fetched_at : float;
  }

  type found = Souls_engine.Ether.found = {
    id : int;
    source_id : string;
    name : string;
    description : string;
    content : string;
    category : string option;
    tags : string list;
    rank : float;
  }

  (** Opens or creates a catalogue; use {!close} on it. *)
  val open_ : string -> db

  (** Adds the sources that souls knows. *)
  val register_known : db -> unit

  val register : db -> source -> unit
  val sources : db -> source list
  val remove_source : db -> string -> unit
  val count : db -> ?source_id:string -> unit -> int
  val entry : db -> int -> entry option
  val search : db -> ?source_id:string -> ?category:string -> ?limit:float -> string -> found list

  (** Creates a soul in [db], usually not the catalogue, from an entry: its content becomes the
      essence. The entry's name and description serve unless others are given. *)
  val manifest : db -> ?now:float -> ?name:string -> ?description:string -> ?slug:string -> entry -> Soul.t

  type 'a task = 'a Souls_engine.Task.t

  type refreshed = Souls_engine.Ether_refresh.result = {
    source_id : string;
    entries_written : int;
    is_skipped : bool;  (** nothing had changed *)
    duration : float;  (** milliseconds *)
  }

  (** Fetches a source again, if it changed. [timeout] is how many milliseconds of silence to bear. *)
  val refresh : db -> ?timeout:float -> string -> refreshed task

  val refresh_all : db -> ?timeout:float -> unit -> refreshed list task
end
