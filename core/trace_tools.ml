(** The tools that write and read traces: dated facts and commitments. *)

open Json_schema

let time = one_of [ plain "integer"; plain "string" ]

let role =
  one_of
    [
      enum [ "owner"; "counterpart"; "subject" ];
      choice "integer" (List.map Json.int [ 0; 1; 2 ]);
    ]

let outcome = enum [ "done"; "dropped" ]

(* {1 Write} *)

let write_schema =
  object_ ~required:[ "action" ]
    [
      ( "action",
        enum
          [
            "record"; "revise"; "settle"; "link"; "unlink"; "tag"; "untag"; "cite"; "roll";
            "record_batch"; "compact";
          ] );
      ( "items",
        list_of (plain "object") ~description:"Record inputs; all succeed or none are written." );
      ("dryRun", boolean "Report compaction without writing.");
      ("vacuum", boolean "Vacuum after explicit compaction.");
      ("id", integer "Trace id.");
      ("traceId", integer "Trace id alias.");
      ("shardId", integer "Citing shard id.");
      ("text", string "Fact or commitment; never credentials.");
      ("reason", string "Reason for this change.");
      ( "souls",
        list_of ~description:"Soul links."
          (object_ ~required:[ "soul"; "role" ]
             [ ("soul", Tool.soul_reference "Linked soul."); ("role", role) ]) );
      ("tags", list_of (string "Category.") ~description:"Category tags.");
      ("dueAt", one_of [ plain "integer"; plain "string"; plain "null" ]);
      ("createdAt", time);
      ("updatedAt", time);
      ("import", boolean "Preserve historical update time; revision reason is import.");
      ("nextDue", time);
      ("at", time);
      ("now", time);
      ("tz", string "IANA time zone.");
      ("weight", one_of [ number "Weight between 0 and 1; null clears."; plain "null" ]);
      ( "supersedes",
        one_of
          [
            integer "Trace being corrected.";
            list_of (integer "Parent id.")
              ~description:"Primary parent followed by merge parents.";
            plain "null";
          ] );
      ("as", outcome);
      ( "settle",
        object_ ~required:[ "as"; "reason" ]
          [ ("as", outcome); ("reason", string "Honest outcome."); ("at", time) ] );
    ]

let write_example = function
  | "settle" -> {|{"action":"settle","id":4,"as":"dropped","reason":"replaced by #9"}|}
  | "link" -> {|{"action":"link","id":4,"souls":[{"soul":"fox","role":"counterpart"}]}|}
  | "unlink" ->
      {|{"action":"unlink","id":4,"souls":[{"soul":"fox","role":"counterpart"}],"reason":"wrong party"}|}
  | "cite" -> {|{"action":"cite","shardId":12,"traceId":4}|}
  | "revise" -> {|{"action":"revise","id":4,"reason":"date moved","dueAt":"+3d"}|}
  | "tag" -> {|{"action":"tag","id":4,"tags":["promise"]}|}
  | "untag" -> {|{"action":"untag","id":4,"tags":["promise"],"reason":"wrong category"}|}
  | _ ->
      {|{"action":"record","text":"Review the draft","souls":[{"soul":"mentor","role":"owner"}],"dueAt":"2026-11-12","tags":["promise"],"weight":0.8}|}

let ask example fields =
  Tool.ask
    ("Provide " ^ Text.concat ", " fields ^ ". Example input: " ^ example)
    fields

(** Finds the linked souls, and tells the primary parent from those merged with it. *)
let prepare db input =
  let link value =
    let soul = Json.get value "soul" in
    let id = if Json.is_text soul then Json.int (Soul.resolve db (Json.to_text soul)) else soul in
    Json.record [ ("soul", id); ("role", Json.get value "role") ]
  in
  let fields = Json.fields input in
  let fields =
    if Json.has input "souls" then
      Json.assign fields "souls" (Json.list link (Json.items (Json.get input "souls")))
    else fields
  in
  let parents = Json.get input "supersedes" in
  let fields =
    let action = Json.to_text (Json.get input "action") in
    (* A trace that rolls another forward supersedes that one, whatever is asked for. *)
    if action = "roll" then fields
    else if not (Json.is_array parents) then
      if action = "record" then List.filter (fun (name, _) -> name <> "mergedFrom") fields else fields
    else
      let first, others =
        match Json.items parents with
        | [] -> (Json.undefined, [])
        | first :: others -> (first, others)
      in
      Json.assign (Json.assign fields "supersedes" first) "mergedFrom" (Json.list Fun.id others)
  in
  Json.record fields

(** The recorded trace, or the fields that are missing, from prepared input. *)
let record db input =
  if Tool.has input [ "text" ] && Json.items (Json.get input "souls") <> [] then
    let trace = Input.trace input ~soul:"soul" in
    let merged_from = if Json.is_array (Json.get input "mergedFrom") then trace.merged_from else [] in
    Ok (Trace_change.record db { trace with merged_from } (Input.context input))
  else Error [ "text"; "souls" ]

let record_all db input =
  let items = Json.get input "items" and lines = Array.of_list (Input.ints "batchLines" input) in
  if not (Json.is_array items) then Fault.raise_ Validation "items is required";
  let common = List.filter (fun name -> Input.is_set name input) [ "import"; "tz" ] in
  let one index item =
    let fail problem =
      let line = if index < Array.length lines then lines.(index) else index + 1 in
      Fault.raise_ Validation ("Line " ^ Num.show line ^ ": " ^ problem)
    in
    let item =
      List.fold_left
        (fun all (name, value) -> Json.assign all name value)
        (List.map (fun name -> (name, Json.get input name)) common)
        (Json.fields item)
    in
    let item = Json.record (Json.assign item "action" (Json.text "record")) in
    match validate write_schema item with
    | _ :: _ as problems -> fail (Text.concat "; " problems)
    | [] -> (
        match record db (prepare db item) with
        | Ok trace -> trace
        | Error fields ->
            fail
              ("Provide " ^ Text.concat ", " fields ^ ". Example input: " ^ write_example "record")
        | exception error when Fault.is_own error -> fail (Fault.message error))
  in
  let traces = Db.transaction db (fun () -> List.mapi one (Json.items items)) in
  Tool.success ("Recorded " ^ Num.show (List.length traces) ^ " traces.") (Codec.traces traces)

let past_tense = function
  | "roll" -> "Rolled"
  | "record" -> "Recorded"
  | "revise" -> "Revised"
  | "settle" -> "Settled"
  | "link" -> "Linked"
  | "unlink" -> "Unlinked"
  | "tag" -> "Tagged"
  | "untag" -> "Untagged"
  | _ -> "Cited"

(** What a change to an existing trace needs to be given. *)
let needs = function
  | "roll" -> [ [ "nextDue" ] ]
  | "revise" -> [ [ "reason" ] ]
  | "settle" -> [ [ "as"; "reason" ] ]
  | "link" -> [ [ "souls" ] ]
  | "unlink" -> [ [ "souls" ]; [ "reason" ] ]
  | "tag" -> [ [ "tags" ] ]
  | "untag" -> [ [ "tags" ]; [ "reason" ] ]
  | "cite" -> [ [ "shardId" ] ]
  | _ -> []

let change db input action id =
  let context = Input.context input in
  let reason = Input.text "reason" input and tags = Input.texts "tags" input in
  let the_reason = Option.value reason ~default:"" in
  let each_link run =
    Db.transaction db (fun () ->
        List.fold_left
          (fun _ link -> Some (run (Input.the_id "soul" link) (Input.role (Json.get link "role"))))
          None
          (Json.items (Json.get input "souls")))
    |> Option.get
  in
  match action with
  | "roll" -> Input.roll db id input
  | "revise" -> Trace_change.revise db id (Input.revision input) context
  | "settle" -> Trace_change.settle db id (Input.settlement input) context
  | "link" -> each_link (fun soul role -> Trace_change.link db id soul role context ?reason)
  | "unlink" ->
      each_link (fun soul role -> Trace_change.unlink db id soul role context ~reason:the_reason)
  | "tag" -> Trace_change.tag db id tags context ?reason
  | "untag" -> Trace_change.untag db id tags context ~reason:the_reason
  | _ -> Trace_change.cite db ~shard_id:(Input.the_id "shardId" input) id context ?reason

(** The answer repeats the fields of the trace on top. *)
let changed input action (trace : Trace.t) =
  let data =
    if action = "cite" then Codec.cited (Input.the_id "shardId" input) trace else Codec.trace trace
  in
  let outcome = if action = "settle" then " as " ^ Input.the_text "as" input else "" in
  let answer =
    Tool.success
      (past_tense action ^ " trace #" ^ Num.show trace.id ^ outcome ^ ".")
      data
      ~entities:[ Tool.trace_ref trace ]
      ~next:[ Tool.review_trace trace.id ]
  in
  { answer with fields = Json.fields data @ answer.fields }

let run_write db input =
  let action = Input.the_text "action" input in
  let example = write_example action in
  let is_given name =
    let value = Json.get input name in
    match name with
    | "souls" | "tags" -> Json.items value <> []
    | "nextDue" -> not (Json.is_undefined value)
    | _ -> Json.is_truthy value
  in
  match action with
  | "compact" ->
      let dry_run = Input.is_set "dryRun" input in
      let result = Trace_change.compact db ~dry_run ~vacuum:(Input.is_set "vacuum" input) in
      Tool.success "Trace revision compaction." (Codec.compaction ~dry_run result)
  | "record_batch" -> record_all db input
  | "record" -> (
      let input = prepare db input in
      match record db input with
      | Ok trace -> changed input action trace
      | Error fields -> ask example fields)
  | _ -> (
      let input = prepare db input in
      let id = Json.get input (if Json.has input "id" then "id" else "traceId") in
      let missing = List.find_opt (fun fields -> not (List.for_all is_given fields)) (needs action) in
      match missing with
      | _ when not (Json.is_truthy id) -> ask example [ "id" ]
      | Some fields -> ask example fields
      | None -> changed input action (change db input action (Json.to_int id)))

let write : Tool.t =
  let name = "trace_soul" in
  {
    name;
    description =
      "Record persistent facts and commitments, revise, settle, roll forward atomically, link, tag, or cite traces.";
    when_to_use = "Use for dated facts, promises, beliefs, approvals, and decisions.";
    when_not_to_use =
      "Use observe_soul for behavioral interpretations and review_traces for reading.";
    is_read_only = false;
    schema = write_schema;
    can_ask = true;
    targets = [ "trace"; "soul"; "shard" ];
    inputs =
      [
        ( "action",
          "record, revise, settle, roll, record_batch, compact, link, unlink, tag, untag, cite." );
      ];
    output = "Trace with top-level id, links, tags, state and revision.";
    run =
      (fun db input ->
        let action = Json.get input "action" in
        let example = write_example (if Json.is_text action then Json.to_text action else "") in
        Tool.guard write_schema ~name ~failed:"Could not change trace."
          ~recovery:("Example input: " ^ example) run_write db input);
  }

(* {1 Read} *)

let review_schema =
  let categories word = list_of (string (word ^ " category.")) ~description:(word ^ " categories.") in
  object_ ~required:[ "view" ]
    [
      ("view", enum [ "list"; "search"; "due"; "show"; "history"; "chain"; "changed"; "stats" ]);
      ("id", integer "Trace id.");
      ("soul", Tool.soul_reference "Linked soul.");
      ("withSoul", Tool.soul_reference "Other soul.");
      ("soulId", Tool.soul_reference "Linked soul.");
      ("withSoulId", Tool.soul_reference "Other soul for settle rate.");
      ("role", role);
      ("state", enum [ "open"; "done"; "dropped" ]);
      ("tag", string "Category; trailing * matches a prefix.");
      ("tagPrefix", string "Category prefix.");
      ("excludeTags", categories "Excluded");
      ("all", boolean "Return all results.");
      ( "query",
        string
          "Text substring for list; literal search terms for search (trailing * matches prefixes)."
      );
      ("tags", categories "Required");
      ("dueBefore", time);
      ("since", time);
      ("now", time);
      ("tz", string "IANA time zone.");
      ("within", string "Window such as 3d or 12h.");
      ("includeRetired", boolean "Include retired souls.");
      ("includeSuperseded", boolean "Include chain ancestors.");
      ("limit", integer "Page size.");
      ("offset", integer "Page offset.");
      ("halfLifeDays", number "Decay half life, default 30 days.");
    ]

let review_example input =
  let view = Json.get input "view" in
  match if Json.is_text view then Json.to_text view else "" with
  | "stats" -> {|{"view":"stats","soul":"mentor","withSoul":"fox","halfLifeDays":30}|}
  | "changed" -> {|{"view":"changed","since":"yesterday"}|}
  | "show" | "history" | "chain" -> Json.print (Json.record [ ("view", view); ("id", Json.int 4) ])
  | _ ->
      let view = if Json.is_nullish view then Json.text "list" else view in
      Json.print (Json.record [ ("view", view); ("soul", Json.text "mentor") ])

let with_details db (trace : Trace.t) =
  let shard_ids =
    Db.all db "SELECT shard_id FROM shard_traces WHERE trace_id=? ORDER BY shard_id"
      [ Db.of_int trace.id ]
      (fun row -> Db.int row (Db.col 0 "shard_id"))
  in
  Json.record
    (Json.fields (Codec.trace trace)
    @ [
        ("chain", Codec.chain (Trace_report.chain db trace.id)); ("shardIds", Codec.ints shard_ids);
      ])

let review_one db view id =
  let trace = Trace.get db id in
  let number = "#" ^ Num.show id ^ "." in
  match view with
  | "history" ->
      let history = Trace.history db id in
      Tool.success
        (Tool.count (List.length history) "revision" ^ " for trace " ^ number)
        (Codec.trace_history history)
  | "chain" ->
      Tool.success ("Chain for trace " ^ number) (Codec.chain (Trace_report.chain db id))
  | _ -> Tool.success ("Trace " ^ number) (with_details db trace)

let review_due db input ~shown =
  let options, within = Input.due input in
  let page = Trace_list.due db options ?within in
  let answer =
    Tool.success
      (Tool.count (List.length page.traces) "due or overdue trace" ^ ".")
      (Codec.traces page.traces)
  in
  let continue offset =
    Tool.use "review_traces" "Continue due results."
      (Json.record (Json.assign (Json.fields shown) "offset" (Json.int offset)))
  in
  let paging =
    [
      ("total", Json.int page.total);
      ("truncated", Json.boolean (page.next <> None));
      ("next", Json.list continue (Option.to_list page.next));
    ]
  in
  { answer with fields = answer.fields @ paging }

let review_changes db input since =
  let changes = Trace_report.changed_since db (Input.moment since) (Input.traces input) in
  let data = Codec.changes changes in
  let count =
    List.fold_left
      (fun count (_, value) -> count + List.length (Json.items value))
      0 (Json.fields data)
  in
  Tool.success (Tool.count count "change" ^ " since " ^ Calendar.to_iso changes.since ^ ".") data

let run_review db input =
  let soul fields name alias =
    let value = Json.get input name in
    let value = if Json.is_undefined value then Json.get input alias else value in
    if Json.is_undefined value then fields
    else Json.assign fields name value
  in
  let found fields name =
    match List.assoc_opt name fields with
    | Some value when Json.is_text value ->
        Json.assign fields name (Json.int (Soul.resolve db (Json.to_text value)))
    | _ -> fields
  in
  let named = soul (soul (Json.fields input) "soulId" "soul") "withSoulId" "withSoul" in
  let named_input = Json.record named in
  let input = Json.record (found (found named "soulId") "withSoulId") in
  match Input.the_text "view" input with
  | "search" -> (
      match Input.text "query" input with
      | None -> Tool.ask "Provide query for search." [ "query" ]
      | Some query ->
          let found = Trace_list.search db query { (Input.traces input) with text = None } in
          Tool.success (Tool.count found.page.total "trace" ^ ".") (Codec.found_traces found))
  | "list" ->
      let page = Trace_list.list db (Input.traces input) in
      Tool.success (Tool.count page.total "trace" ^ ".") (Codec.trace_page page)
  | "due" -> review_due db input ~shown:named_input
  | "stats" ->
      let stats =
        Trace_report.stats db (Input.traces input)
          ?with_soul_id:(Input.int "withSoulId" input)
          ?half_life:(Input.number "halfLifeDays" input)
      in
      Tool.success "Trace statistics." (Codec.stats stats ~has_tables:(Schema.has_traces db))
  | "changed" ->
      let since = Json.get input "since" in
      if Json.is_undefined since then
        Tool.ask
          {|Provide since. Example input: {"view":"changed","since":"2026-11-10","tz":"Europe/Berlin"}|}
          [ "since" ]
      else review_changes db input since
  | view -> (
      match Input.int "id" input with
      | None ->
          Tool.ask
            ("Provide id. Example input: {\"view\":\"" ^ view ^ "\",\"id\":1}")
            [ "id" ]
      | Some id -> review_one db view id)

let review : Tool.t =
  let name = "review_traces" in
  {
    name;
    description =
      "Read traces, due commitments, revision history, chains, store changes, and statistics.";
    when_to_use = "Review persistent facts and commitments without writing.";
    when_not_to_use = "Use trace_soul to write or settle traces.";
    is_read_only = true;
    schema = review_schema;
    can_ask = true;
    targets = [ "trace"; "soul" ];
    inputs = [ ("view", "list, search, due, show, history, chain, changed, stats.") ];
    output = "Trace records or requested read-only report.";
    run =
      (fun db input ->
        let example = "Example input: " ^ review_example input in
        Tool.guard review_schema ~name ~invalid:(Some example)
          ~failed:("Could not review traces. " ^ example)
          run_review db input);
  }
