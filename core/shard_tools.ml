(** The tools that search and record observations. *)

open Json_schema

(* {1 Search} *)

let search_schema =
  object_ ~description:"Search or list shards."
    [
      ( "status",
        enum
          [ "pending"; "sealed"; "faded"; "all" ]
          ~description:"Filter status; defaults to pending for list and all for search." );
      ("offset", integer "Skip this many results.");
      ("query", string "FTS5 search query. Omit to list pending shards.");
      ("soulId", Tool.soul_reference "Filter by soul ID.");
      ("tags", list_of (plain "string") ~description:"Filter by all supplied topic tags.");
      ("limit", integer "Maximum results.");
    ]

let run_search db input =
  let input = Tool.resolve db input in
  let query = match Input.text "query" input with Some "" -> None | query -> query in
  let soul_id = Input.int "soulId" input in
  let page = Shard.page db (Input.shards input) ?query ~now:(Input.now input) in
  let count = List.length page.items in
  let summary =
    match query with
    | Some query -> Tool.count count "shard" ^ " matching \"" ^ query ^ "\"."
    | None -> Tool.count count "pending shard" ^ "."
  in
  let about make = Option.to_list (Option.map make soul_id) in
  Tool.success summary
    (Json.record
       [
         ("shards", Codec.shards page.items);
         ("count", Json.int count);
         ("total", Json.int page.total);
         ("hasMore", Json.boolean page.has_more);
       ])
    ~entities:(about Tool.soul_id_ref)
    ~next:(about (fun id -> Tool.inspect id))

let search : Tool.t =
  let name = "search_souls" in
  {
    name;
    description =
      "Search shards by content using full-text search, or list pending shards with optional filters.";
    when_to_use =
      "Use this to find specific observations by content (with query) or to browse pending shards (without query). Filter by soul, tags, or limit as needed.";
    when_not_to_use =
      {js|Do not use this to view the structured evidence report — use inspect_souls_item with includeEvidence. Do not use this to deposit observations — use observe_soul.|js};
    is_read_only = true;
    schema = search_schema;
    can_ask = false;
    targets = [ "shard" ];
    inputs =
      [
        ("query", "FTS5 search query. Omit to list pending shards by recency.");
        ("soulId", "Filter shards attributed to this soul.");
        ("tags", "Filter shards by all supplied topic tags.");
        ("limit", "Maximum results to return (default 100, maximum 1000).");
      ];
    output = "Matching or listed shards with count.";
    run = Tool.guard search_schema ~name ~failed:"Could not search shards." run_search;
  }

(* {1 Observe} *)

let time_schema = [ plain "integer"; plain "string" ]

let observe_schema =
  let texts description = list_of (plain "string") ~description in
  let ids description = list_of (plain "integer") ~description in
  let souls about = list_of (Tool.soul_reference about) ~description:about in
  object_ ~required:[ "action" ] ~description:"Deposit behavioral observations for a soul."
    ([
       ("id", integer "Shard ID for show, history, retract or supersede.");
       ("by", integer "Replacement shard ID for supersede.");
       ("reason", string "Reason for retraction.");
       ( "action",
         enum [ "drop"; "drop_batch"; "reveal"; "retract"; "supersede"; "show"; "history" ] );
       ( "occurredAt",
         one_of time_schema ~description:"Observation timestamp, ISO or epoch milliseconds." );
       ("tz", string "IANA zone for local ISO datetimes; defaults to TZ, then host zone.");
       ("idempotencyKey", string "Unique ingestion key.");
       ("ref", string "External evidence reference.");
       ("now", integer "Timestamp in epoch milliseconds; occurredAt takes precedence.");
     ]
    @ Tool.readiness_schema
    @ [
        ("content", string "Behavioral observation text.");
        ("source", string "Evidence channel origin label.");
        ("soulIds", souls "Soul IDs to attribute this observation to.");
        ("tags", texts "Optional topic tags.");
        ("traceIds", ids "Trace citations.");
        ("sealed", boolean "If true, shard is deferred until revealed.");
        ( "shards",
          list_of ~description:"Array of shards for batch deposit."
            (object_
               ~required:[ "content"; "source"; "soulIds" ]
               [
                 ("content", string "Observation text.");
                 ("source", string "Evidence source.");
                 ("soulIds", souls "Attributed souls.");
                 ("tags", texts "Topic tags.");
                 ("traceIds", ids "Trace citations.");
                 ("sealed", boolean "Defer until revealed.");
                 ("tz", string "IANA time zone for local ISO datetimes.");
                 ("occurredAt", one_of time_schema);
                 ("idempotencyKey", string "Unique ingestion key.");
                 ("ref", string "External evidence reference.");
                 ("now", integer "Timestamp in epoch milliseconds.");
               ]) );
        ("shardIds", ids "Shard IDs to reveal.");
      ])

let secret_warning =
  Tool.warning "partial_match"
    "Observation resembles a credential; evidence should not store secrets."

let warn_of_secrets contents = if List.exists Credential.is_in contents then [ secret_warning ] else []

let change db input action =
  let id =
    match Input.int "id" input with
    | Some id -> id
    | None -> Fault.raise_ Validation "id is required."
  in
  let by = Input.int "by" input in
  let withdraw by = Shard.withdraw db id ?reason:(Input.text "reason" input) ?by ~now:(Clock.now ()) in
  let shard =
    match action with
    | "supersede" when by = None -> Fault.raise_ Validation "by is required."
    | "supersede" -> withdraw by
    | "retract" -> withdraw None
    | _ -> Shard.get db id
  in
  Tool.success
    ("Shard " ^ Num.show id ^ ": " ^ action ^ ".")
    (Json.record [ ("shard", Codec.shard shard) ])
    ~entities:[ Tool.shard_ref shard ]

let drop db input =
  let shard = Input.shard input in
  let occurred = Json.get input "occurredAt" in
  let now = if Json.is_number occurred then Some (Json.to_number occurred) else shard.now in
  let result =
    Drop.one db { shard with now } (Tool.checks input) ~inserted_at:(Input.now input)
  in
  let id = Num.show result.shard.id and ready = List.length result.triggers in
  Tool.success
    (if result.is_duplicate then "Shard " ^ id ^ " already recorded (duplicate idempotency key)."
     else
       "Shard " ^ id ^ " deposited"
       ^ (if ready > 0 then {js| — crystallization threshold reached|js} else "")
       ^ ".")
    (Json.record
       ((("shardId", Json.int result.shard.id) :: Codec.truth "duplicate" result.is_duplicate)
       @ [
           ("shard", Codec.shard result.shard);
           ("crystallizationTriggers", Codec.ints result.triggers);
         ]))
    ~entities:[ Tool.shard_ref result.shard ]
    ~next:(List.map (fun id -> Tool.inspect id) (result.triggers @ shard.soul_ids))
    ~warnings:
      ((if ready > 0 then
          [
            Tool.warning "partial_match"
              (Tool.count ready "soul" ^ " reached crystallization readiness.");
          ]
        else [])
      @ warn_of_secrets [ shard.content ])

let drop_all db input =
  let trace_ids = Input.ints "traceIds" input in
  let shard item : Drop.input =
    let shard = Input.shard item in
    {
      shard with
      tz = (if shard.tz = None then Input.text "tz" input else shard.tz);
      trace_ids = (if Json.is_nullish (Json.get item "traceIds") then trace_ids else shard.trace_ids);
    }
  in
  let shards = List.map shard (Json.items (Json.get input "shards")) in
  let ((results, triggers) as result) = Drop.many db shards (Input.readiness input) in
  let count = List.length results in
  let duplicates =
    List.length (List.filter (fun (result : Drop.result) -> result.is_duplicate) results)
  in
  Tool.success
    (if duplicates > 0 then
       Tool.count (count - duplicates) "shard"
       ^ " deposited, "
       ^ Tool.count duplicates "duplicate"
       ^ " skipped."
     else Tool.count count "shard" ^ " deposited.")
    (Json.record
       [
         ("duplicates", Json.int duplicates);
         ("result", Codec.dropped_all result);
         ("shardCount", Json.int count);
         ("crystallizationTriggers", Codec.ints triggers);
       ])
    ~entities:(List.map (fun (result : Drop.result) -> Tool.shard_ref result.shard) results)
    ~warnings:(warn_of_secrets (List.map (fun (shard : Drop.input) -> shard.content) shards))

let reveal db ids =
  let revealed = Shard.reveal db ids ~now:(Clock.now ()) in
  let count = List.length revealed in
  Tool.success
    (Tool.count count "sealed shard" ^ " revealed.")
    (Json.record [ ("revealedCount", Json.int count) ])
    ~entities:(List.map Tool.shard_ref revealed)

let run_observe db input =
  let input = Tool.resolve db input in
  match Input.the_text "action" input with
  | "drop" ->
      let needed = [ "content"; "source"; "soulIds" ] in
      if Tool.has input needed then drop db input
      else
        Tool.ask_for input needed "Provide content, source, and soulIds."
          ~summary:"content, source, and soulIds are required for drop."
  | "drop_batch" ->
      if Json.items (Json.get input "shards") <> [] then drop_all db input
      else
        Tool.ask "Provide a non-empty shards array." [ "shards" ]
          ~summary:"shards array is required for drop_batch."
  | "reveal" -> (
      match Input.ints "shardIds" input with
      | [] ->
          Tool.ask "Provide a non-empty shardIds array." [ "shardIds" ]
            ~summary:"shardIds is required for reveal."
      | ids -> reveal db ids)
  | action -> change db input action

let observe : Tool.t =
  let name = "observe_soul" in
  {
    name;
    description =
      "Deposit behavioral observations (shards) for one or more souls, or reveal previously sealed shards.";
    when_to_use =
      {js|Use this whenever you have a behavioral observation to record — delegation outcome, session note, reflection, feedback. Use drop_batch for importing multiple observations at once. Use reveal to unlock deferred shards at the appropriate moment (task completion, session close).|js};
    when_not_to_use =
      {js|Do not use this to read evidence — use search_souls or inspect_souls_item. Do not use this to add traits — use refine_soul.|js};
    is_read_only = false;
    schema = observe_schema;
    can_ask = true;
    targets = [ "shard"; "soul" ];
    inputs =
      [
        ( "action",
          "drop: single shard, drop_batch: multiple shards at once, reveal: unseal shards; retract: withdraw with reason; supersede: replace by another shard; show/history: retained shard metadata."
        );
        ("content", "The behavioral observation text (for drop).");
        ( "source",
          {|The evidence channel origin label, e.g. "delegation", "manual_review" (for drop).|} );
        ("soulIds", "IDs of the souls this observation is attributed to (for drop).");
        ("tags", {|Optional topic tags, e.g. ["error_handling", "docker"] (for drop).|});
        ("sealed", "If true, shard is hidden until revealed (for drop).");
        ("shards", "Array of shard inputs to deposit in one transaction (for drop_batch).");
        ("shardIds", "IDs of sealed shards to reveal (for reveal).");
      ];
    output = "The deposited shard(s) with crystallization trigger notifications.";
    run = Tool.guard observe_schema ~name ~failed:"Could not deposit observation." run_observe;
  }
