(** The single JSON shape of every record, shared by the command line, the MCP server and the npm
    package. The order of the fields is part of what is promised. *)

let int = Json.int
let num = Json.number
let text = Json.text
let bool = Json.boolean
let ints = Json.list int
let texts = Json.list text
let nullable encode = function Some value -> encode value | None -> Json.null
let optional name encode = function Some value -> [ (name, encode value) ] | None -> []
let unless_empty name encode = function [] -> [] | list -> [ (name, encode list) ]
let truth name condition = if condition then [ (name, bool true) ] else []

(* {1 Souls and traits} *)

let soul (s : Soul.t) =
  Json.record
    ((("id", int s.id) :: optional "externalId" text s.external_id)
    @ [
        ("name", text s.name);
        ("slug", nullable text s.slug);
        ("essence", text s.essence);
        ("description", text s.description);
        ("level", int s.level);
        ("createdAt", num s.created_at);
        ("updatedAt", num s.updated_at);
        ("deletedAt", nullable num s.deleted_at);
        ("lastAttunedAt", nullable num s.last_attuned_at);
        ("isDormant", bool (Soul.is_dormant s));
      ])

let souls = Json.list soul

let trait_fields (t : Trait.t) =
    [
      ("id", int t.id);
      ("soulId", int t.soul_id);
      ("principle", text t.principle);
      ("provenance", text t.provenance);
      ("generation", int t.generation);
      ("status", text (Trait.status_name t.status));
      ("mergedInto", nullable int t.merged_into);
      ("createdAt", num t.created_at);
      ("updatedAt", num t.updated_at);
    ]

let trait t = Json.record (trait_fields t)

let trait_with_warnings t warnings =
  Json.record (trait_fields t @ unless_empty "warnings" texts warnings)

let traits = Json.list trait

(* {1 Shards} *)

let trace_reference (id, state) =
  Json.record [ ("id", int id); ("state", text (Trace.state_name state)) ]

let shard ?(traces = []) (s : Shard.t) =
  Json.record
    ((("id", int s.id) :: optional "withdrawnAt" num s.withdrawn_at)
    @ optional "withdrawalReason" text s.withdrawal_reason
    @ optional "supersededBy" int s.superseded_by
    @ optional "insertedAt" num s.inserted_at
    @ optional "occurredAt" num s.occurred_at
    @ optional "idempotencyKey" text s.idempotency_key
    @ optional "ref" text s.ref_
    @ [
        ("content", text s.content);
        ("source", text s.source);
        ("status", text (if s.is_faded then "faded" else "pending"));
        ("sealed", bool s.is_sealed);
        ("soulIds", ints s.soul_ids);
        ("traitIds", ints s.trait_ids);
        ("tags", texts s.tags);
        ("createdAt", num s.created_at);
        ("updatedAt", num s.updated_at);
      ]
    @ unless_empty "traces" (Json.list trace_reference) traces)

let shards = Json.list (fun s -> shard s)

let shard_page (p : Shard.page) =
  Json.record
    [ ("items", shards p.items); ("total", int p.total); ("hasMore", bool p.has_more) ]

let dropped (r : Drop.result) =
  Json.record
    ([ ("shard", shard r.shard); ("crystallizationTriggers", ints r.triggers) ]
    @ truth "duplicate" r.is_duplicate)

let dropped_all (results, triggers) =
  Json.record
    ([
       ("shards", shards (List.map (fun (r : Drop.result) -> r.shard) results));
       ("crystallizationTriggers", ints triggers);
     ]
    @ unless_empty "results" (Json.list dropped) results)

let counts name = Json.list (fun (key, count) -> Json.record [ (name, text key); ("count", int count) ])

(* {1 Readiness} *)

let convergence_fields = function
  | None -> []
  | Some (c : Readiness.convergence) ->
      [
        ("convergedClusterCount", int c.converged);
        ("largestClusterSize", int c.largest);
        ("traceBackedCount", int c.trace_backed);
      ]

let ready (soul_id, (r : Readiness.t)) =
  Json.record
    ((("soulId", int soul_id) :: convergence_fields r.convergence)
    @ [
        ("pendingCount", int r.pending);
        ("sourceDiversity", int r.source_diversity);
        ("ageSpreadDays", num r.age_spread_days);
        ("clusterCount", int r.clusters);
        ("priorityScore", num r.priority);
      ])

let profile (p : Profile.t) =
  let check = Option.bind p.check (fun (c : Readiness.t) -> c.convergence) in
  Json.record
    ([
       ("soul", soul p.soul);
       ("activeTraits", traits p.traits);
       ("activeTraitCount", int (List.length p.traits));
       ("traitLimit", num p.trait_limit);
       ("atCapacity", bool p.is_full);
       ("pendingShardCount", int p.pending);
       ("crystallizationReady", bool p.is_ready);
     ]
    @ convergence_fields check
    @ optional "readinessReason" text (Option.bind p.check (fun (c : Readiness.t) -> c.reason))
    @ [
        ("freshness", num p.freshness);
        ("headroom", num p.headroom);
        ("evidenceRatio", num p.evidence_ratio);
        ("health", num p.health);
      ])

let maintenance (r : Maintenance.result) =
  Json.record [ ("fadedShardCount", int r.faded); ("readySouls", Json.list ready r.ready) ]

let review (r : Maintenance.review) =
  Json.record
    [
      ("id", int r.id);
      ("soulId", int r.soul_id);
      ("reason", nullable text r.reason);
      ("createdAt", num r.created_at);
    ]

(* {1 Evidence} *)

let alignment = function
  | Evidence.Novel -> Json.record [ ("kind", text "novel") ]
  | Reinforcing { trait_id; similarity } ->
      Json.record
        [
          ("kind", text "reinforcing"); ("traitId", int trait_id); ("similarity", num similarity);
        ]

let cluster ~behind (options : Evidence.options) (c : Evidence.cluster) =
  let members = if options.is_full then c.members else Evidence.shown options c.members in
  Json.record
    ([
       ("members", Json.list (fun s -> shard s ~traces:(behind s)) members);
       ("weight", num c.weight);
       ("sourceDiversity", int c.source_diversity);
       ("avgFreshness", num c.freshness);
       ("alignment", alignment c.alignment);
       ( "sharedWith",
         Json.list
           (fun (id, count) -> Json.record [ ("soulId", int id); ("shardCount", int count) ])
           c.shared_with );
     ]
    @ if options.is_full then [] else [ ("totalMembers", int c.size) ])

let evidence (options : Evidence.options) (r : Evidence.report) =
  let signal (s : Evidence.signal) =
    Json.record
      [
        ("traitId", int s.trait_id);
        ("principle", text s.principle);
        ("tenure", num s.tenure);
        ("citationCount", int s.citations);
        ("citationDensity", num s.density);
        ("essenceRedundancy", num s.redundancy);
        ("stale", bool s.is_stale);
        ("survivalCount", int s.survived);
      ]
  in
  let tension (t : Evidence.tension) =
    Json.record
      [
        ("traitIdA", int t.trait_a);
        ("traitIdB", int t.trait_b);
        ("principleA", text t.principle_a);
        ("principleB", text t.principle_b);
        ("description", text (Evidence.describe_tension t));
      ]
  in
  let suggestion (s : Evidence.suggestion) =
    Json.record
      [
        ("traitIds", ints s.trait_ids);
        ("principles", texts s.principles);
        ("similarity", num s.similarity);
      ]
  in
  let candidate (c : Evidence.candidate) =
    Json.record
      [ ("traitId", int c.trait_id); ("principle", text c.principle); ("score", num c.score) ]
  in
  Json.record
    [
      ("soulId", int r.soul_id);
      ("pendingCount", int r.pending);
      ("clusters", Json.list (cluster ~behind:(Evidence.behind r) options) r.clusters);
      ("traitSignals", Json.list signal r.signals);
      ("tensions", Json.list tension r.tensions);
      ("consolidationSuggestions", Json.list suggestion r.consolidations);
      ("promotionCandidates", Json.list candidate r.promotions);
      ("suggestedActions", texts r.actions);
      ("shardVelocity", num r.velocity);
      ("renderedMarkdown", text (Evidence.markdown r options));
    ]

(* {1 Levels and revisions} *)

let level (l : Level.t) =
  Json.record
    [
      ("id", int l.id);
      ("soulId", int l.soul_id);
      ("level", int l.level);
      ("essenceBefore", text l.essence_before);
      ("essenceAfter", text l.essence_after);
      ("traitsConsolidated", ints l.consolidated);
      ("traitsPromoted", ints l.promoted);
      ("traitsCarried", ints l.carried);
      ("traitsMerged", ints l.merged);
      ("createdAt", num l.created_at);
    ]

let levels = Json.list level

let levelled ((snapshot : Level.t), warnings) =
  Json.record
    ([ ("level", int snapshot.level); ("snapshot", level snapshot) ]
    @ unless_empty "warnings" texts warnings)

let verdict (v : Level.verdict) =
  let backed =
    Json.list (fun (id, count) -> Json.record [ ("traitId", int id); ("count", int count) ])
  in
  let is_flawed = v.missing <> [] || v.duplicate <> [] || v.invalid <> [] in
  let error =
    ( "error",
      Json.record
        [
          ("missingTraitIds", ints v.missing);
          ("duplicateTraitIds", ints v.duplicate);
          ("invalidTraitIds", ints v.invalid);
        ] )
  in
  Json.record
    (if v.is_valid || is_flawed then
       (if v.is_valid then optional "traceBackedCount" backed v.backed else [])
       @ [ ("valid", bool v.is_valid) ]
       @ (if v.is_valid then [] else [ error ])
       @ unless_empty "errors" texts v.errors
       @ unless_empty "warnings" texts v.warnings
     else
       [ ("valid", bool false); error; ("errors", texts v.errors); ("warnings", texts v.warnings) ])

let revision (r : Revision.t) =
  Json.record
    ([
       ("id", int r.id);
       ("entity", text (Revision.entity_name r.entity));
       ("entityId", int r.entity_id);
       ("soulId", int r.soul_id);
       ("oldText", nullable text r.old_text);
       ("newText", text r.new_text);
       ("reason", nullable text r.reason);
       ("operator", nullable text r.operator);
       ("createdAt", num r.created_at);
     ]
    @ unless_empty "shardIds" ints r.shard_ids
    @ unless_empty "traceIds" ints r.trace_ids)

let revisions = Json.list revision

(* {1 Publications} *)

let trimmed (r : Publication.rendered) =
  Json.record [ ("traitIds", ints r.left_out); ("essenceChars", num r.cut_off) ]

let rendered_fields (r : Publication.rendered) =
  [
    ("text", text r.text);
    ("block", text r.block);
    ("trimmed", trimmed r);
    ("current", text r.current);
    ("exists", bool r.exists);
  ]

let rendered r = Json.record (rendered_fields r)

let published (p : Publication.published) =
  Json.record
    (rendered_fields p.rendered
    @ [ ("fileHash", text p.file_hash); ("blockHash", text p.block_hash) ])

let difference (d : Publication.difference) =
  Json.record
    [
      ("same", bool d.is_same);
      ("markerFound", bool d.has_markers);
      ("added", texts d.added);
      ("removed", texts d.removed);
      ("lines", texts d.lines);
    ]

(* {1 Traces} *)

let trace = Trace.to_json
let traces = Json.list trace

(** A trace and the shard that was just given it as backing. *)
let cited shard_id t = Json.record (Trace.fields t @ [ ("shardId", int shard_id) ])

let trace_page_fields (p : Trace_list.page) =
  [
    ("traces", traces p.traces);
    ("total", int p.total);
    ("truncated", bool (p.next <> None));
    ("next", nullable int p.next);
  ]

let trace_page p = Json.record (trace_page_fields p)

let found_traces (f : Trace_list.found) =
  let ranked =
    List.map2
      (fun trace rank -> Json.record (Trace.fields trace @ [ ("rank", nullable num rank) ]))
      f.page.traces f.ranks
  in
  Json.record
    [
      ("traces", Json.list Fun.id ranked);
      ("total", int f.page.total);
      ("truncated", bool (f.page.next <> None));
      ("next", nullable int f.page.next);
      ("mode", text (if f.by_words then "fts" else "substring"));
    ]

let chain (c : Trace_report.chain) =
  Json.record [ ("traces", traces c.traces); ("certainty", nullable num c.certainty) ]

let trace_revision (r : Trace.revision) =
  Json.record
    [
      ("id", int r.id);
      ("traceId", int r.trace_id);
      ("revision", int r.number);
      ("kind", text r.kind);
      ("snapshot", r.snapshot);
      ("reason", nullable text r.reason);
      ("createdAt", num r.created_at);
    ]

let trace_history = Json.list trace_revision

let settled (s : Trace_report.settled) =
  Json.record
    [
      ("done", int s.finished);
      ("dropped", int s.dropped);
      ("overdueOpen", int s.overdue);
      ("rate", nullable num s.rate);
    ]

(* An untouched database has always answered in another order. *)
let stats ~has_tables (s : Trace_report.stats) =
  let pair second encode =
    Json.list (fun (id, value) -> Json.record [ ("id", int id); (second, encode value) ])
  in
  let overdue =
    Json.list
      (fun (id, count) -> Json.record [ ("soulId", int id); ("count", int count) ])
      s.overdue_owned
  in
  let linked (o : Trace_report.overdue) =
    Json.record
      [
        ("soulId", int o.soul_id);
        ("count", int o.count);
        ("owner", int o.owner);
        ("counterpart", int o.counterpart);
        ("subject", int o.subject);
      ]
  in
  let overdue_by_soul = Json.list linked s.overdue_linked in
  let rate (s : Trace_report.settled) = nullable num s.rate in
  let tagged =
    [
      ("promiseSettleRateTagged", rate s.settled_promises);
      ("promiseSettleRateTaggedDetails", settled s.settled_promises);
    ]
  in
  let totals =
    [
      ("headsTotal", int s.heads_total);
      ("headsTruncated", bool (List.length s.chains < s.heads_total));
      ("weightsTotal", int s.weights_total);
      ("weightsTruncated", bool (List.length s.weights < s.weights_total));
    ]
  in
  let settling =
    [
      ("overdue", overdue);
      ("promiseSettleRate", rate s.settled);
      ("promiseSettleRateDetails", settled s.settled);
      ("chains", pair "certainty" num s.chains);
    ]
  in
  let weights = ("weights", pair "weight" num s.weights) in
  Json.record
    (if has_tables then (("overdueBySoul", overdue_by_soul) :: tagged) @ totals @ settling @ [ weights ]
     else settling @ totals @ (("overdueBySoul", overdue_by_soul) :: tagged) @ [ weights ])

let changes (c : Trace_report.changes) =
  let rows = Json.list Fun.id in
  Json.record
    (trace_page_fields c.page
    @ [
        ("shards", rows c.shards);
        ("revisions", rows c.revisions);
        ("levelUps", rows c.level_ups);
        ("attunements", rows c.attunements);
        ("newlyDue", traces c.newly_due);
        ("cursor", num c.cursor);
        ("since", num c.since);
      ])

let compaction ~dry_run (c : Trace_change.compaction) =
  Json.record
    [
      ("bytesBefore", int c.bytes_before);
      ("bytesAfter", int c.bytes_after);
      ("revisions", int c.revisions);
      ("dryRun", bool dry_run);
    ]
