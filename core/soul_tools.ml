(** The tools that review, refine and manage souls. *)

open Json_schema

let ids description = list_of (plain "integer") ~description
let texts_field = Codec.unless_empty "warnings" Codec.texts

(** Who did what, or [ask] when the soul is not named. *)
let with_soul input ~ask run =
  if Tool.has input [ "soulId" ] then run (Input.the_id "soulId" input) else ask ()

let history db soul_id =
  [
    ("history", Codec.revisions (Revision.history db ~soul_id));
    ( "reviews",
      Json.list Fun.id
        (Db.all db "SELECT * FROM soul_reviews WHERE soul_id=? ORDER BY id DESC"
           [ Db.of_int soul_id ] (fun row -> Json.record (Db.fields row))) );
  ]

(* {1 Review} *)

let review_schema =
  object_ ~required:[ "view" ] ~description:"Review souls or run maintenance."
    (Tool.readiness_schema
    @ [
        ("soulId", Tool.soul_reference "Soul to review.");
        ("noChange", boolean "Record a review without edits and stamp attuned.");
        ("reason", string "Review reason.");
        ( "view",
          enum
            [ "list"; "maintenance"; "readiness"; "history" ]
            ~description:"The operation to perform." );
      ])

let run_review db input =
  let input = Tool.resolve db input in
  let inspect_first most ready =
    List.map (fun (id, _) -> Tool.inspect id) (Slice.take most ready)
  in
  let is_unchanged = Input.is_set "noChange" input in
  match Input.the_text "view" input with
  | view when is_unchanged || view = "history" ->
      with_soul input
        ~ask:(fun () -> Fault.other "soulId is required.")
        (fun id ->
          if is_unchanged then
            ignore
              (Maintenance.review_no_change db id ?reason:(Input.text "reason" input)
                 ~now:(Clock.now ()));
          Tool.success "Review history." (Json.record (history db id)))
  | "list" ->
      let souls = Soul.list db in
      Tool.success
        (Tool.count (List.length souls) "active soul" ^ ".")
        (Json.record [ ("souls", Codec.souls souls) ])
        ~entities:(List.map Tool.soul_ref souls)
  | "maintenance" ->
      let result =
        Maintenance.run db (Input.readiness input)
          ?threshold:(Input.number "fadeCitationThreshold" input)
      in
      let ready = Tool.count (List.length result.ready) "soul" ^ " ready for refinement." in
      Tool.success
        ("Maintenance complete: " ^ Num.show result.faded ^ " shards faded, " ^ ready)
        (Json.record [ ("maintenance", Codec.maintenance result) ])
        ~next:(inspect_first 3 result.ready)
        ~warnings:(if result.ready = [] then [] else [ Tool.warning "partial_match" ready ])
  | _ ->
      let ready = Readiness.ready_souls db (Input.readiness input) in
      Tool.success
        (Tool.count (List.length ready) "soul" ^ " ready for refinement.")
        (Json.record [ ("readySouls", Json.list Codec.ready ready) ])
        ~next:(inspect_first 5 ready)

let review : Tool.t =
  let name = "review_souls" in
  {
    name;
    description =
      "List all active souls, run the maintenance cycle, or check crystallization readiness.";
    when_to_use =
      "Use list to discover active souls. Use maintenance to run the standard maintenance pass (fades exhausted shards + checks readiness) as part of a regular cycle. Use readiness to check which souls are ready for refinement without running maintenance.";
    when_not_to_use =
      {js|Do not use this to inspect a specific soul in detail — use inspect_souls_item. Do not use this to search shards — use search_souls.|js};
    is_read_only = false;
    schema = review_schema;
    can_ask = false;
    targets = [ "soul" ];
    inputs =
      [
        ( "view",
          "list: all active souls, maintenance: run fade + readiness cycle, readiness: crystallization status only."
        );
      ];
    output = "Depends on view: soul list, maintenance result, or readiness records.";
    run = Tool.guard review_schema ~name ~failed:"Could not review souls." run_review;
  }

(* {1 Inspect} *)

let inspect_schema =
  object_ ~required:[ "soulId" ] ~description:"Inspect a soul in full detail."
    ([
       ("order", enum [ "citations"; "density" ] ~description:"Render order (default citations).");
       ("full", boolean "Retain all selected cluster members in evidence payloads.");
       ("maxMembersPerCluster", integer "Maximum cluster members rendered (default 5).");
       ("history", boolean "Include wording revision history.");
     ]
    @ Tool.readiness_schema
    @ [
        ("soulId", Tool.soul_reference "The soul ID to inspect.");
        ( "includeEvidence",
          boolean "Include evidence report with clusters and signals. Default false." );
        ("includeProvenance", boolean "Include provenance in rendered identity. Default false.");
      ])

let run_inspect db input =
  let input = Tool.resolve db input in
  let id = Input.the_id "soulId" input in
  let profile =
    Profile.read db id (Input.readiness input) ?trait_limit:(Input.number "traitLimit" input)
  in
  let prompt = { (Input.prompt input) with commitments = None; now = None } in
  let rendered = Publication.render db id prompt in
  let history = if Input.is_set "history" input then history db id else [] in
  let evidence =
    if not (Input.is_set "includeEvidence" input) then []
    else
      let shown = Input.report input in
      let options =
        { Evidence.defaults with is_full = shown.is_full; shown_members = shown.shown_members }
      in
      [ ("evidence", Codec.evidence options (Evidence.report db id options ~now:(Clock.now ()))) ]
  in
  let traits =
    Num.show (List.length profile.traits) ^ "/" ^ Num.to_string profile.trait_limit
  in
  Tool.success
    ("Soul \"" ^ profile.soul.name ^ {js|" — level |js} ^ Num.show profile.soul.level ^ ", " ^ traits
   ^ " traits, " ^ Num.show profile.pending ^ " pending shards.")
    (Json.record
       ([ ("profile", Codec.profile profile); ("renderedIdentity", Json.text rendered) ]
       @ history @ evidence))
    ~entities:[ Tool.soul_ref profile.soul ]
    ~next:
      [
        Tool.search ~soul_id:id (); Tool.refine "add_trait" id "Add a trait based on evidence.";
      ]
    ~warnings:
      (if profile.is_full then
         [
           Tool.warning "capacity_warning"
             ("Soul is at trait capacity (" ^ traits ^ {js|) — level-up recommended.|js});
         ]
       else [])

let inspect : Tool.t =
  let name = "inspect_souls_item" in
  {
    name;
    description =
      "Get the full profile, rendered identity block, and optionally the evidence report for a single soul.";
    when_to_use =
      {js|Use this when you need the complete current state of a soul — traits, capacity, health, rendered identity — before deciding on a refinement action. Add includeEvidence when you need the clustered evidence report with signals and suggested actions.|js};
    when_not_to_use =
      {js|Do not use this to search across shards — use search_souls. Do not use this to make changes — use refine_soul, level_up_soul, or manage_soul.|js};
    is_read_only = true;
    schema = inspect_schema;
    can_ask = false;
    targets = [ "soul" ];
    inputs =
      [
        ("soulId", "The soul to inspect.");
        ( "includeEvidence",
          "If true, include the full evidence report (clusters, signals, suggested actions). Default: false."
        );
        ( "includeProvenance",
          "If true, include trait provenance in the rendered identity block (full mode). Default: false (lean mode for system prompts)."
        );
      ];
    output =
      "Soul profile with traits and health, rendered identity block markdown, and optionally the evidence report.";
    run = Tool.guard inspect_schema ~name ~failed:"Could not inspect soul." run_inspect;
  }

(* {1 Refine} *)

let refine_schema =
  object_ ~required:[ "action" ] ~description:"Make a targeted refinement mutation to a soul."
    ([
       ( "action",
         enum
           [
             "refine_with_evidence";
             "add_trait";
             "revise_trait";
             "revert_trait";
             "reactivate_trait";
             "cite_shard";
             "stamp_attuned";
           ]
           ~description:"The refinement action to perform." );
     ]
    @ Tool.readiness_schema
    @ [
        ("soulId", Tool.soul_reference "Soul ID (required for add_trait, stamp_attuned).");
        ( "traitId",
          integer "Trait ID (required for revise_trait, revert_trait, reactivate_trait, cite_shard)."
        );
        ("principle", string "The cognitive rule text.");
        ("provenance", string "Evidence chain justifying the trait.");
        ("strict", boolean "Enforce readiness, evidence, and capacity checks.");
        ("operator", string "Named operator correction; bypasses the strict evidence gate.");
        ("reason", string "Reason for the wording change.");
        ("shardIds", ids "Supporting shard IDs.");
        ("traitLimit", integer "Override active trait capacity.");
        ("expectedRevision", integer "Expected latest revision id (0 for none).");
        ( "refineAction",
          enum [ "add"; "revise" ]
            ~description:"Atomic refinement operation; inferred from traitId when omitted." );
        ("shardId", integer "Shard ID to link (for cite_shard).");
      ])

let trait_data trait warnings =
  Json.record (("trait", Codec.trait trait) :: texts_field warnings)

let partial = List.map (Tool.warning "partial_match")

let refine_with_evidence db input =
  let needed = [ "soulId"; "principle"; "provenance"; "shardIds" ] in
  if not (Tool.has input needed) then
    Fault.raise_ Validation "soulId, principle, provenance, and shardIds are required.";
  let trait_id = Input.int "traitId" input in
  let action =
    match Input.text "refineAction" input with
    | Some "add" -> Refine.Add
    | None when not (Tool.has input [ "traitId" ]) -> Add
    | _ -> Revise trait_id
  in
  let trait, warnings =
    Refine.with_evidence db (Input.the_id "soulId" input) action
      ~principle:(Input.the_text "principle" input)
      ~provenance:(Input.the_text "provenance" input)
      (Input.evidence input)
      ?limit:(Input.number "traitLimit" input)
      ?expected_revision:(Input.number "expectedRevision" input)
  in
  Tool.success "Refinement applied." (trait_data trait warnings) ~warnings:(partial warnings)

let add_trait db input =
  let limit = Input.number "traitLimit" input and id = Input.the_id "soulId" input in
  let trait, warnings =
    Refine.add_trait db id ?limit
      ~principle:(Input.the_text "principle" input)
      ~provenance:(Input.the_text "provenance" input)
      { (Input.evidence input) with check = Tool.checks input }
  in
  let limit = Option.value limit ~default:Trait.default_limit in
  let active = Trait.count_active db id in
  let is_full = float_of_int active >= limit in
  Tool.success
    ("Trait added to soul " ^ Num.show id ^ ": \"" ^ trait.principle ^ "\"")
    (trait_data trait warnings)
    ~entities:[ Tool.soul_id_ref id; Tool.trait_ref trait ]
    ~next:[ Tool.inspect id ]
    ~warnings:
      ((if is_full then
          [
            Tool.warning "capacity_warning"
              ("Soul now at capacity (" ^ Num.show active ^ "/" ^ Num.to_string limit ^ ").");
          ]
        else [])
      @ partial warnings)

let change_trait db input action =
  let id = Input.the_id "traitId" input and now = Clock.now () in
  let done_, trait, warnings, data =
    match action with
    | "revise_trait" ->
        let cause = { (Refine.cause (Input.evidence input)) with shard_ids = [] } in
        let trait =
          Refine.revise_trait db id cause ~now
            ?principle:(Input.text "principle" input)
            ?provenance:(Input.text "provenance" input)
        in
        ("revised", trait, [], Codec.trait trait)
    | "revert_trait" ->
        let trait = Trait.revert db id ~now in
        ("reverted", trait, [], Codec.trait trait)
    | _ ->
        let trait, warnings =
          Trait.reactivate db id ~now ?strict:(Input.flag "strict" input)
            ?limit:(Input.number "traitLimit" input)
        in
        ("reactivated", trait, warnings, Codec.trait_with_warnings trait warnings)
  in
  Tool.success
    ("Trait " ^ Num.show id ^ " " ^ done_ ^ ".")
    (Json.record (("trait", data) :: texts_field warnings))
    ~entities:[ Tool.trait_ref trait ]

let run_refine db input =
  let input = Tool.resolve db input in
  match Input.the_text "action" input with
  | "refine_with_evidence" -> refine_with_evidence db input
  | "add_trait" ->
      let needed = [ "soulId"; "principle"; "provenance" ] in
      if Tool.has input needed then add_trait db input
      else
        Tool.ask_for input needed "Provide soulId, principle, and provenance."
          ~summary:"soulId, principle, and provenance are required for add_trait."
  | "cite_shard" ->
      let needed = [ "shardId"; "traitId" ] in
      if not (Tool.has input needed) then
        Tool.ask_for input needed "Provide shardId and traitId."
          ~summary:"shardId and traitId are required for cite_shard."
      else
        let id = Input.the_id "shardId" input and trait_id = Input.the_id "traitId" input in
        Db.transaction db (fun () -> Shard.cite db id ~trait_id ~now:(Clock.now ()));
        Tool.success
          ("Shard " ^ Num.show id ^ " cited for trait " ^ Num.show trait_id ^ ".")
          (Json.record [ ("traitId", Json.int trait_id) ])
  | "stamp_attuned" ->
      with_soul input
        ~ask:(fun () ->
          Tool.ask "Provide a soulId." [ "soulId" ] ~summary:"soulId is required for stamp_attuned.")
        (fun id ->
          ignore (Soul.stamp_attuned db id ~now:(Clock.now ()));
          Tool.success
            ("Attunement timestamp stamped for soul " ^ Num.show id ^ ".")
            (Json.record [ ("soulId", Json.int id) ]))
  | action ->
      if Tool.has input [ "traitId" ] then change_trait db input action
      else
        Tool.ask "Provide a traitId." [ "traitId" ]
          ~summary:("traitId is required for " ^ action ^ ".")

let refine : Tool.t =
  let name = "refine_soul" in
  {
    name;
    description =
      "Add, revise, revert, or reactivate traits; cite evidence; apply atomic refinement with revision conflict checks.";
    when_to_use =
      "Use after inspecting the evidence report (inspect_souls_item with includeEvidence) to make targeted identity mutations: add a new trait from a novel cluster, revise a stale trait, revert a trait that is causing regression, cite shards to earn provenance, stamp attuned after completing a refinement pass.";
    when_not_to_use =
      {js|Do not use this for consolidation and essence rewriting — use level_up_soul. Do not use this to deposit observations — use observe_soul.|js};
    is_read_only = false;
    schema = refine_schema;
    can_ask = true;
    targets = [ "soul"; "trait"; "shard" ];
    inputs =
      [
        ( "action",
          "add_trait, revise_trait, revert_trait, reactivate_trait, cite_shard, stamp_attuned, or refine_with_evidence. New evidence gates warn by default; strict enforces them; operator records a correction."
        );
        ("soulId", "Required for add_trait, stamp_attuned.");
        ("traitId", "Required for revise_trait, revert_trait, reactivate_trait, cite_shard.");
        ("principle", "The cognitive rule (for add_trait, revise_trait).");
        ("provenance", "Evidence chain justifying the trait (for add_trait, revise_trait).");
        ("shardId", "Shard to link (for cite_shard).");
      ];
    output = "The affected trait record, or a confirmation for cite_shard/stamp_attuned.";
    run = Tool.guard refine_schema ~name ~failed:"Could not refine soul." run_refine;
  }

(* {1 Level up} *)

let level_up_schema =
  let group =
    object_
      ~required:[ "sourceTraitIds"; "mergedPrinciple"; "mergedProvenance" ]
      [
        ("sourceTraitIds", ids "Trait IDs to merge.");
        ("mergedPrinciple", string "The merged principle.");
        ("mergedProvenance", string "The merged provenance.");
      ]
  in
  object_ ~required:[ "action"; "soulId" ] ~description:"Execute or validate a soul level-up."
    [
      ("action", enum [ "validate"; "execute"; "revert" ] ~description:"The operation to perform.");
      ("readiness", enum [ "converged"; "legacy" ]);
      ("minClusterSize", integer "Minimum converged cluster size, default 3.");
      ("minSourceDiversity", integer "Minimum source diversity for planless readiness (default 2).");
      ( "minSpreadDays",
        number "Minimum occurrence spread in days for planless readiness (default 1)." );
      ("traitLimit", integer "Override active trait capacity.");
      ("strict", boolean "Reject new validation errors instead of warning.");
      ("soulId", Tool.soul_reference "The soul ID.");
      ( "plan",
        object_
          ~required:[ "newEssence"; "consolidations"; "promotedTraitIds"; "carriedTraitIds" ]
          ~description:"The level-up plan; omit with validate to report readiness and blockers."
          [
            ("newEssence", string "The new essence narrative after level-up.");
            ("consolidations", list_of group ~description:"Consolidation groups.");
            ("promotedTraitIds", ids "Trait IDs to absorb into essence.");
            ("carriedTraitIds", ids "Trait IDs to carry unchanged.");
          ] );
    ]

let report_readiness db id input =
  let profile =
    Profile.read db id (Input.readiness input) ?trait_limit:(Input.number "traitLimit" input)
  in
  let blockers =
    (if profile.is_ready then []
     else
       [
         Option.value
           (Option.bind profile.check (fun (check : Readiness.t) -> check.reason))
           ~default:
             "Soul is not crystallization-ready: check pending count, source diversity, occurrence spread, recency and cluster diversity.";
       ])
    @
    if profile.is_full then []
    else
      [
        "Soul has "
        ^ Num.show (List.length profile.traits)
        ^ "/"
        ^ Num.to_string profile.trait_limit
        ^ " active traits; consolidation is normally performed near capacity.";
      ]
  in
  Tool.success
    (if blockers = [] then "Soul is ready for a level-up plan."
     else "Level-up readiness: " ^ Text.concat " " blockers)
    (Json.record
       [
         ("ready", Json.boolean (blockers = []));
         ("blockers", Codec.texts blockers);
         ("profile", Codec.profile profile);
       ])
    ~entities:[ Tool.soul_id_ref id ]

let run_level_up db input =
  let input = Tool.resolve db input in
  let id = Input.the_id "soulId" input in
  let strict = Input.flag "strict" input and limit = Input.number "traitLimit" input in
  let entities = [ Tool.soul_id_ref id ] in
  match (Input.the_text "action" input, Input.field "plan" Input.plan input) with
  | "validate", None -> report_readiness db id input
  | "validate", Some plan ->
      let verdict = Level.validate db id plan ?strict ?limit in
      Tool.success ~entities
        (if verdict.is_valid then "Level-up plan is valid."
         else {js|Level-up plan has errors — see data.|js})
        (Codec.verdict verdict)
  | "execute", None ->
      Tool.ask "Provide a LevelUpPlan. Validate it first." [ "plan" ]
        ~summary:"plan is required for execute."
  | "execute", Some plan ->
      let ((level, warnings) as result) = Level.up db id plan (Tool.checks input) ?strict ?limit in
      Tool.success ~entities
        ("Soul " ^ Num.show id ^ " leveled up to level " ^ Num.show level.level ^ ".")
        (Json.record
           ([ ("result", Codec.levelled result); ("soulId", Json.int id) ] @ texts_field warnings))
        ~next:[ Tool.inspect id ]
  | _ ->
      let warnings = ref [] in
      Level.revert db id ~now:(Clock.now ())
        ~on_warning:(fun warning -> warnings := warning :: !warnings);
      Tool.success ~entities
        ("Level-up reverted for soul " ^ Num.show id ^ ".")
        (Json.record (("soulId", Json.int id) :: texts_field (List.rev !warnings)))
        ~next:[ Tool.inspect id ]

let level_up : Tool.t =
  let name = "level_up_soul" in
  {
    name;
    description =
      {js|Validate, execute, or revert a level-up plan for a soul — consolidating traits, promoting knowledge into essence, and incrementing the generation.|js};
    when_to_use =
      "Use validate without a plan to check readiness and blockers, or with a plan to check it before executing it. Use execute when the plan is validated and the soul is ready for restructuring. Use revert to undo the last level-up if the outcome was wrong.";
    when_not_to_use =
      {js|Do not use this for targeted trait mutations — use refine_soul. Do not use this unless the soul is at or near trait capacity and crystallization is ready.|js};
    is_read_only = false;
    schema = level_up_schema;
    can_ask = true;
    targets = [ "soul" ];
    inputs =
      [
        ( "action",
          "validate: check plan completeness, execute: apply the plan, revert: undo last level-up."
        );
        ("soulId", "The soul to level up.");
        ( "plan",
          "The level-up plan (required for execute; omit for a readiness and blockers check with validate)."
        );
      ];
    output = "Validation result, level-up result with snapshot, or revert confirmation.";
    run =
      Tool.guard level_up_schema ~name ~failed:"Could not perform level-up operation." run_level_up;
  }

(* {1 Manage} *)

let manage_schema =
  object_ ~required:[ "action" ] ~description:"Create or manage a soul lifecycle."
    ([
       ( "action",
         enum
           [ "create"; "update"; "retire"; "awaken"; "config_set"; "config_get"; "config_list" ]
           ~description:"The operation to perform." );
       ("externalId", string "Unique external identity binding.");
       ("key", string "Configuration key (strict).");
       ("value", string "Configuration value: true or false.");
       ("strict", boolean "Enforce readiness and evidence checks for essence changes.");
       ("operator", string "Named operator correction.");
       ("reason", string "Reason for the change.");
       ("shardIds", ids "Supporting shard IDs.");
       ("slug", string "Stable soul slug.");
       ("name", string "Soul name.");
       ("essence", string "Soul essence narrative.");
       ("description", string "Soul description.");
     ]
    @ Tool.readiness_schema
    @ [ ("soulId", Tool.soul_reference "Soul ID.") ])

let configure db input action =
  let key = Input.the_text "key" input in
  if action = "config_set" then Config.set db key (Input.the_text "value" input);
  let settings = Config.all db in
  let shown =
    if key = "" then settings
    else
      let fallback = if key = "strict" then "false" else "" in
      [ (key, Option.value (List.assoc_opt key settings) ~default:fallback) ]
  in
  let config = Json.record (List.map (fun (key, value) -> (key, Json.text value)) shown) in
  Tool.success "Configuration." (Json.record [ ("config", config) ])

let create db input =
  let soul = Soul.create db (Input.soul input) ~now:(Clock.now ()) in
  Tool.success
    ("Soul \"" ^ soul.name ^ "\" created (ID: " ^ Num.show soul.id ^ ").")
    (Json.record [ ("soul", Codec.soul soul) ])
    ~entities:[ Tool.soul_ref soul ]
    ~next:[ Tool.inspect soul.id ~name:soul.name ]

let change_soul db input action id =
  let done_, (soul, warnings) =
    match action with
    | "update" ->
        let evidence = { (Input.evidence input) with check = Tool.checks input } in
        ("updated", Refine.update db id (Input.changes input) evidence)
    | "retire" -> ("retired", (Soul.retire db id ~now:(Clock.now ()), []))
    | _ -> ("awakened", (Soul.awaken db id ~now:(Clock.now ()) (), []))
  in
  Tool.success
    ("Soul " ^ Num.show id ^ " " ^ done_ ^ ".")
    (Json.record (("soul", Codec.soul soul) :: texts_field warnings))
    ~entities:[ Tool.soul_ref soul ]
    ~next:(if action = "awaken" then [ Tool.inspect id ~name:soul.name ] else [])

let run_manage db input =
  let input = Tool.resolve db input in
  match Input.the_text "action" input with
  | ("config_set" | "config_get" | "config_list") as action -> configure db input action
  | "create" ->
      let needed = [ "name"; "essence"; "description" ] in
      if Tool.has input needed then create db input
      else
        Tool.ask_for input needed "Provide name, essence, and description."
          ~summary:"name, essence, and description are required to create a soul."
  | action ->
      with_soul input (change_soul db input action) ~ask:(fun () ->
          Tool.ask "Provide a soulId." [ "soulId" ]
            ~summary:("soulId is required for " ^ action ^ "."))

let manage : Tool.t =
  let name = "manage_soul" in
  {
    name;
    description = "Create, update, retire, or awaken a soul; read or set database configuration.";
    when_to_use =
      "Use create to bootstrap a new soul with an initial essence. Use update to change the name, essence, or description without incrementing the level. Use retire to mark a soul as dormant. Use awaken to restore a dormant soul.";
    when_not_to_use =
      {js|Do not use update to restructure identity — use level_up_soul. Do not use this to make trait changes — use refine_soul.|js};
    is_read_only = false;
    schema = manage_schema;
    can_ask = true;
    targets = [ "soul" ];
    inputs =
      [
        ("action", "create, update, retire, or awaken.");
        ("name", "Soul name (required for create; optional for update).");
        ("essence", "Soul essence narrative (required for create; optional for update).");
        ("description", "Soul description (required for create; optional for update).");
        ("soulId", "Soul ID (required for update, retire, awaken).");
      ];
    output = "The created or modified soul record.";
    run = Tool.guard manage_schema ~name ~failed:"Could not manage soul." run_manage;
  }
