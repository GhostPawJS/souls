(** The [read] namespace of the npm package. *)

let getSoul db id = Given.found Codec.soul (Soul.find db id)
let getSoulByName db name = Given.found Codec.soul (Soul.by_name db name)
let getSoulByExternalId db external_id = Given.found Codec.soul (Soul.by_external_id db external_id)
let listSouls db = Codec.souls (Soul.list db)
let listDormantSouls db = Codec.souls (Soul.list_dormant db)

let getSoulProfile db id options =
  Codec.profile
    (Profile.read db id (Input.readiness options) ?trait_limit:(Input.number "traitLimit" options))

let renderSoul db id options = Publication.render db id (Input.prompt options)

let renderPublication db id options =
  Codec.rendered (Publication.prepare db id (Input.prompt options) (Input.target (Given.options options)))

let diffSoul db id file marker content =
  let marker = Input.marker marker in
  Codec.difference
    (if Json.is_nullish content then Publication.compare_file db id file ~marker
     else Publication.compare db id (Json.to_text content) ~marker)

(* {1 Settings} *)

let getSoulsConfig db =
  Json.record (List.map (fun (key, value) -> (key, Json.text value)) (Config.all db))

let resolveStrict db strict =
  if Json.is_undefined strict then Json.boolean (Config.resolve_strict db None) else strict

let getTraitLimit options =
  Json.number (Input.the_number "traitLimit" options ~default:Trait.default_limit)

(* {1 Traits, levels and revisions} *)

let getTrait db id = Given.found Codec.trait (Trait.find db id)
let countActiveTraits db soul_id = Trait.count_active db soul_id

let listTraits db soul_id options =
  let status = Input.said "status" options in
  let known = List.find_opt (fun known -> Some (Trait.status_name known) = status) Trait.statuses in
  (* No trait has a status that does not exist. *)
  if status <> None && known = None then Codec.traits []
  else
    Codec.traits
      (Trait.list db soul_id ?status:known ?generation:(Input.wanted "generation" options))

let getLevelHistory db soul_id = Codec.levels (Level.history db soul_id)

let validateLevelUpPlan db soul_id plan options =
  Codec.verdict
    (Level.validate db soul_id (Input.plan plan) ?strict:(Input.flag "strict" options)
       ?limit:(Input.number "traitLimit" options))

let getRevisionHistory db options =
  Codec.revisions
    (Revision.history db ?soul_id:(Input.wanted "soulId" (Given.options options))
       ?trait_id:(Input.wanted "traitId" options) ?limit:(Input.number "limit" options))

(* {1 Shards} *)

(* No shard has a status that does not exist. *)
let has_unknown_status options =
  match Input.field "status" Input.words options with Some name -> Input.filter name = None | None -> false

let shards ?query db options =
  if has_unknown_status options then []
  else Shard.list db (Input.shards options) ?query ~now:(Input.now options)

let shard_page ?query db options =
  Codec.shard_page
    (if has_unknown_status options then { items = []; total = 0; has_more = false }
     else Shard.page db (Input.shards options) ?query ~now:(Input.now options))

let listShards db options = Codec.shards (shards db options)
let listShardsPage db options = shard_page db options

(* Without a query, a search finds everything. *)
let sought query options =
  let status = Json.get options "status" in
  if Json.is_undefined query && Json.is_nullish status then
    Json.record (Json.assign (Json.fields options) "status" (Json.text "all"))
  else options

let query_of query = if Json.is_undefined query then None else Some (Json.to_text query)
let searchShards db query options = Codec.shards (shards db (sought query options) ?query:(query_of query))
let searchShardsPage db query options = shard_page db (sought query options) ?query:(query_of query)
let pendingShardCount db soul_id = Shard.pending_count db soul_id
let soul_id value = if Json.is_undefined value then None else Some (Json.to_int value)
let shardCountsBySource db soul = Codec.counts "source" (Shard.by_source db ?soul_id:(soul_id soul))
let shardCountsByTag db soul = Codec.counts "tag" (Shard.by_tag db ?soul_id:(soul_id soul))

let shardCountsPerSoul db =
  Json.list
    (fun (id, count) ->
      Json.record [ ("soulId", Json.int id); ("pendingCount", Json.int count) ])
    (Shard.by_soul db)

let formatEvidence db soul_id options =
  let report = Input.report options in
  Codec.evidence report (Evidence.report db soul_id report ~now:(Input.now options))

let crystallizationReadiness db options =
  Json.list Codec.ready (Readiness.ready_souls db (Input.readiness options))

let runMaintenance db options =
  Codec.maintenance
    (Maintenance.run db (Input.readiness options)
       ?threshold:(Input.number "fadeCitationThreshold" options))

(* {1 Traces} *)

let getTrace db id = Codec.nullable Codec.trace (Trace.find db id)
let listTraces db options = Codec.trace_page (Trace_list.list db (Input.traces (Given.options options)))

let searchTraces db options =
  let query = Json.get options "query" in
  if not (Json.is_text query) then Fault.raise_ Validation "query is required"
  else
    Codec.found_traces
      (Trace_list.search db (Json.to_text query) { (Input.traces options) with text = None })

let dueTraces db options =
  let options, within = Input.due (Given.options options) in
  Codec.traces (Trace_list.due db options ?within).traces

let traceChain db id = Codec.chain (Trace_report.chain db id)
let traceHistory db id = Codec.trace_history (Trace.history db id)

let traceStats db options =
  Codec.stats ~has_tables:(Schema.has_traces db)
    (Trace_report.stats db (Input.traces (Given.options options))
       ?with_soul_id:(Input.wanted "withSoulId" options)
       ?half_life:(Input.number "halfLifeDays" options))

let changedSince db since options =
  Codec.changes (Trace_report.changed_since db (Input.moment since) (Input.traces (Given.options options)))

let traceTablesExist = Schema.has_traces
