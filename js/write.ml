(** The [write] namespace of the npm package. *)

let setSoulsConfig db key value = Config.set db key value

(* {1 Souls} *)

let createSoul db input = Codec.soul (Soul.create db (Input.soul input) ~now:(Input.now input))

let updateSoul db id input =
  Given.with_hidden_warnings Codec.soul
    (Refine.update db id (Input.changes (Given.input input)) (Input.evidence input))

let retireSoul db id options = Codec.soul (Soul.retire db id ~now:(Input.now options))

let awakenSoul db id options =
  Codec.soul (Soul.awaken db id ?name:(Input.said "name" options) ~now:(Input.now options) ())

let stampAttuned db id options = Codec.soul (Soul.stamp_attuned db id ~now:(Input.now options))

let reviewNoChange db id options =
  Codec.review
    (Maintenance.review_no_change db id ?reason:(Input.text "reason" (Given.options options))
       ~now:(Input.now options))

let publishSoul db id options =
  Codec.published (Publication.publish db id (Input.prompt options) (Input.target options))

(* {1 Traits and levels} *)

let addTrait db soul_id input options =
  Given.with_hidden_warnings Codec.trait
    (Refine.add_trait db soul_id
       ~principle:(Input.the_text "principle" input)
       ~provenance:(Input.the_text "provenance" input)
       (Input.evidence input) ?limit:(Input.number "traitLimit" options))

let reviseTrait db id input =
  Codec.trait
    (Refine.revise_trait db id ?principle:(Input.said "principle" (Given.input input))
       ?provenance:(Input.said "provenance" input)
       (Refine.cause (Input.evidence input))
       ~now:(Input.now input))

let revertTrait db id options = Codec.trait (Trait.revert db id ~now:(Input.now options))

let reactivateTrait db id options =
  let trait, warnings =
    Trait.reactivate db id ?strict:(Input.flag "strict" options)
      ?limit:(Input.number "traitLimit" options)
      ~now:(Input.now options)
  in
  Codec.trait_with_warnings trait warnings

let refineWithEvidence db input =
  let action =
    if Input.text "action" input = Some "add" then Refine.Add else Revise (Input.int "traitId" input)
  in
  let evidence = { (Input.evidence input) with shard_ids = Input.the_ints "shardIds" input } in
  Given.with_hidden_warnings Codec.trait
    (Refine.with_evidence db (Input.the_id "soulId" input) action evidence
       ?principle:(Input.said "principle" input)
       ?provenance:(Input.said "provenance" input)
       ?limit:(Input.number "traitLimit" input)
       ?expected_revision:(Input.strict_field "expectedRevision" Json.to_number input))

let levelUp db soul_id plan options =
  Codec.levelled
    (Level.up db soul_id (Input.plan plan) (Input.readiness options)
       ?strict:(Input.flag "strict" options) ?limit:(Input.number "traitLimit" options))

let revertLevelUp db soul_id options =
  let warn : Json.t -> string -> unit =
    [%mel.raw "(options, warning) => { options?.onWarning?.(warning); }"]
  in
  Level.revert db soul_id ~on_warning:(warn options) ~now:(Input.now options)

(* {1 Shards} *)

let dropShard db input options =
  Codec.dropped
    (Drop.one db (Input.shard input) (Input.readiness options)
       ?inserted_at:(Input.number "insertedAt" options))

let dropShards db inputs options =
  Codec.dropped_all (Drop.many db (List.map Input.shard (Input.listed inputs "inputs")) (Input.readiness options))

let citeShard db id trait_id options =
  Shard.cite db id ~trait_id ~now:(Input.now options);
  Codec.shard (Shard.get db id)

let revealShards db ids options =
  Codec.shards (Shard.reveal db (List.map Json.to_int (Input.listed ids "shardIds")) ~now:(Input.now options))

let fadeExhaustedShards db options =
  Shard.fade_exhausted db ?threshold:(Input.number "fadeCitationThreshold" options)
    ~now:(Input.now options)

(* {1 Traces} *)

let initTraceTables = Schema.install_traces
let reason options = Input.said "reason" (Given.options options)
let the_reason options = Option.value (reason options) ~default:""
let recordTrace db input = Codec.trace (Trace_change.record db (Input.trace input) (Input.context input))

let recordTraceBatch db items =
  Codec.traces
    (Trace_change.record_all db
       (List.map (fun item () -> (Input.trace item, Input.context item)) (Input.listed items "items")))

let reviseTrace db id input =
  Codec.trace (Trace_change.revise db id (Input.revision input) (Input.context input))

let settleTrace db id input =
  Codec.trace (Trace_change.settle db id (Input.settlement input) (Input.context input))

let rollTrace db id input = Codec.trace (Input.roll db id (Given.input input))

let linkTraceSoul db id soul_id role options =
  Codec.trace
    (Trace_change.link db id soul_id (Input.role role) (Input.context options)
       ?reason:(reason options))

let unlinkTraceSoul db id soul_id role options =
  Codec.trace
    (Trace_change.unlink db id soul_id (Input.role role) ~reason:(the_reason options)
       (Input.context options))

let tags values = List.map Json.to_text (Input.listed values "tags")

let tagTrace db id names options =
  Codec.trace
    (Trace_change.tag db id (tags names) (Input.context options) ?reason:(reason options))

let untagTrace db id names options =
  Codec.trace
    (Trace_change.untag db id (tags names) ~reason:(the_reason options) (Input.context options))

let citeTrace db shard_id id options =
  Codec.cited shard_id
    (Trace_change.cite db ~shard_id id (Input.context options) ?reason:(reason options))

let compactTraces db options =
  let dry_run = Input.is_set "dryRun" (Given.options options) in
  Codec.compaction ~dry_run
    (Trace_change.compact db ~dry_run ~vacuum:(Input.is_set "vacuum" options))
