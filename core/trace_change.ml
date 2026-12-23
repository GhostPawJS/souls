(** Every way a trace can change; each leaves a revision behind. *)

type context = Moment.context

(** Text that says something and gives nothing away. *)
let safe_text text field =
  if Text.is_blank text then Fault.raise_ Validation (field ^ " must be non-empty text");
  if Credential.is_in text then Fault.raise_ Validation (field ^ " contains a credential");
  Text.trim text

let safe_reason = Option.map (fun reason -> safe_text reason "reason")

let check_weight weight =
  if not (Num.is_finite weight && weight >= 0. && weight <= 1.) then
    Fault.raise_ Validation "weight must be between 0 and 1 or null"

let bump db id ~now =
  Db.run db "UPDATE soul_traces SET revision=revision+1, updated_at=? WHERE id=?"
    [ Db.of_real now; Db.of_int id ]

(** The trace after a change, which goes on record. *)
let finish db id kind ~reason ~now =
  bump db id ~now;
  let trace = Option.get (Trace.read db id) in
  Trace.keep_revision db trace kind ~reason ~now;
  trace

let change db id kind ~reason context apply =
  Db.transaction db (fun () ->
      Schema.install_traces db;
      let before = Trace.get db id in
      let reason = safe_reason reason in
      let now = Moment.now context in
      apply before ~now;
      finish db id kind ~reason ~now)

(* {1 Links and tags} *)

let add_link db id soul_id role ~now =
  Db.run db "INSERT OR IGNORE INTO soul_trace_souls VALUES (?,?,?,?)"
    [ Db.of_int id; Db.of_int soul_id; Db.of_int (Trace.role_code role); Db.of_real now ]

let link ?reason db id soul_id role context =
  change db id "link" ~reason context (fun _ ~now ->
      Soul.demand db soul_id;
      add_link db id soul_id role ~now)

let unlink db id soul_id role ~reason context =
  change db id "unlink" ~reason:(Some reason) context (fun _ ~now:_ ->
      Soul.demand db soul_id;
      Db.run db "DELETE FROM soul_trace_souls WHERE trace_id=? AND soul_id=? AND role=?"
        [ Db.of_int id; Db.of_int soul_id; Db.of_int (Trace.role_code role) ];
      let left =
        Db.one db "SELECT 1 AS one FROM soul_trace_souls WHERE trace_id=?" [ Db.of_int id ]
          (fun row -> Db.int row (Db.col 0 "one"))
      in
      if left = None then Fault.raise_ Validation "Cannot remove the last soul link")

let tag ?reason db id tags context =
  change db id "tag" ~reason context (fun _ ~now:_ ->
      List.iter
        (fun tag ->
          Db.run db "INSERT OR IGNORE INTO soul_trace_tags VALUES (?,?)"
            [ Db.of_int id; Db.of_text tag ])
        (Shard.normalize_tags tags))

let untag db id tags ~reason context =
  change db id "untag" ~reason:(Some reason) context (fun _ ~now:_ ->
      List.iter
        (fun tag ->
          Db.run db "DELETE FROM soul_trace_tags WHERE trace_id=? AND tag=?"
            [ Db.of_int id; Db.of_text tag ])
        (Shard.normalize_tags tags))

(** Has a shard give the trace as its backing. *)
let cite ?reason db ~shard_id id context =
  change db id "cite" ~reason context (fun _ ~now ->
      Shard.demand_citable db shard_id;
      Db.run db "INSERT OR IGNORE INTO shard_traces VALUES (?,?,?)"
        [ Db.of_int shard_id; Db.of_int id; Db.of_real now ])

(* {1 Settling} *)

type settlement = { state : Trace.state; reason : string; at : Moment.t option }

let settle db id { state; reason; at } context =
  Db.transaction db (fun () ->
      Schema.install_traces db;
      let before = Trace.get db id in
      let reason = safe_text reason "reason" in
      if state = Open then Fault.raise_ Validation "as must be done|dropped";
      if before.state <> Open then
        Fault.raise_ Conflict ("Trace #" ^ Num.show id ^ " is already settled");
      let now = Moment.now context in
      let at = Option.fold at ~none:now ~some:(fun at -> Moment.resolve at ~field:"at" context) in
      Db.run db "UPDATE soul_traces SET state=?,settled_at=?,settle_reason=? WHERE id=?"
        [ Db.of_int (Trace.state_code state); Db.of_real at; Db.of_text reason; Db.of_int id ];
      finish db id "settle" ~reason:(Some reason) ~now)

(* {1 Succession} *)

(** Whether the trace [id], or a new one, may take the place of [target]. *)
let check_supersedes ?id db target =
  let exists =
    Db.one db "SELECT id FROM soul_traces WHERE id=?" [ Db.of_int target ] (fun row ->
        Db.int row (Db.col 0 "id"))
  in
  if exists = None then Trace.missing target;
  if id = Some target then Fault.raise_ Validation "A trace cannot supersede itself";
  let has_merges = Trace.has_merges db in
  let c_child = Db.col 0 "child" in
  let successors sql = Db.all db sql [ Db.of_int target ] (fun row -> Db.int row c_child) in
  let successors =
    successors "SELECT id AS child FROM soul_traces WHERE supersedes=?"
    @
    if has_merges then
      successors "SELECT trace_id AS child FROM soul_trace_merges WHERE parent_id=?"
    else []
  in
  if List.exists (fun successor -> id <> Some successor) successors then
    Fault.raise_ Conflict "Trace already has a successor";
  let is_wrong =
    Db.one db
      (Trace.ancestors ~has_merges ^ " SELECT id FROM chain WHERE id=? OR depth=1000 LIMIT 1")
      [ Db.of_int target; Db.of_int_opt id ]
      (fun row -> Db.int row (Db.col 0 "id"))
  in
  if is_wrong <> None then
    Fault.raise_ Validation "Supersedes cycle or chain depth exceeds 1000"

let check_parents supersedes merged_from =
  let parents = Option.to_list supersedes @ merged_from in
  if List.compare_lengths (List.sort_uniq compare parents) parents <> 0 then
    Fault.raise_ Validation "Duplicate supersedes parent"

let merge db id parent ~now =
  check_supersedes db parent ~id;
  Db.run db "INSERT INTO soul_trace_merges VALUES (?,?,?)"
    [ Db.of_int id; Db.of_int parent; Db.of_real now ]

(* {1 Recording} *)

type input = {
  text : string;
  souls : (int * Trace.role) list;
  tags : string list;
  weight : float option;
  created_at : Moment.t option;
  updated_at : Moment.t option;
  due_at : Moment.t option;
  supersedes : int option;
  merged_from : int list;
  reason : string option;
  settlement : settlement option;
  is_import : bool;  (** keeps the times of another system *)
}

let record db input context =
  Db.transaction db (fun () ->
      Schema.install_traces db;
      let text = safe_text input.text "text" in
      let reason = safe_reason input.reason in
      if input.souls = [] then
        Fault.raise_ Validation "souls requires at least one soul link";
      List.iter (fun (soul_id, _) -> Soul.demand db soul_id) input.souls;
      let present = Moment.now context in
      let time value field ~default =
        Option.fold value ~none:default ~some:(fun value -> Moment.resolve value ~field context)
      in
      let created = time input.created_at "createdAt" ~default:present in
      let now =
        if input.is_import then time input.updated_at "updatedAt" ~default:created else present
      in
      check_parents input.supersedes input.merged_from;
      Option.iter (check_supersedes db) input.supersedes;
      Option.iter check_weight input.weight;
      let due = Option.map (fun due -> Moment.resolve due ~field:"dueAt" context) input.due_at in
      let id =
        Db.insert db
          "INSERT INTO soul_traces(text,weight,created_at,updated_at,due_at,supersedes) VALUES (?,?,?,?,?,?)"
          [
            Db.of_text text;
            Db.of_real_opt input.weight;
            Db.of_real created;
            Db.of_real now;
            Db.of_real_opt due;
            Db.of_int_opt input.supersedes;
          ]
      in
      List.iter (fun (soul_id, role) -> add_link db id soul_id role ~now) input.souls;
      List.iter
        (fun tag ->
          Db.run db "INSERT INTO soul_trace_tags VALUES (?,?)" [ Db.of_int id; Db.of_text tag ])
        (Shard.normalize_tags input.tags);
      List.iter (fun parent -> merge db id parent ~now) input.merged_from;
      let trace = Option.get (Trace.read db id) in
      Trace.keep_revision db trace "record"
        ~reason:(if input.is_import then Some "import" else reason)
        ~now;
      match input.settlement with
      | None -> trace
      | Some settlement -> settle db id settlement { context with now = Some (At now) })

(** All or nothing; complaints name the line. *)
let record_all db inputs =
  Db.transaction db (fun () ->
      List.mapi
        (fun index read ->
          try
            let input, context = read () in
            record db input context
          with error ->
            Fault.raise_ Validation
              ("Line " ^ string_of_int (index + 1) ^ ": " ^ Fault.message error))
        inputs)

(* {1 Revising} *)

type 'a edit = Keep | Set of 'a

type revision = {
  text : string option;
  due_at : Moment.t option edit;
  weight : float option edit;
  supersedes : int option edit;
  merged_from : int list option;
  reason : string;
}

let edited edit ~before = match edit with Keep -> before | Set value -> value

let revise db id (input : revision) context =
  Db.transaction db (fun () ->
      Schema.install_traces db;
      let before = Trace.get db id in
      let reason = safe_text input.reason "reason" in
      let now = Moment.now context in
      let supersedes = edited input.supersedes ~before:before.supersedes in
      Option.iter (check_supersedes db ~id) supersedes;
      check_parents supersedes (Option.value input.merged_from ~default:before.merged_from);
      Option.iter
        (fun parents ->
          List.iter (check_supersedes db ~id) parents;
          Db.run db "DELETE FROM soul_trace_merges WHERE trace_id=?" [ Db.of_int id ];
          List.iter
            (fun parent ->
              Db.run db "INSERT INTO soul_trace_merges VALUES (?,?,?)"
                [ Db.of_int id; Db.of_int parent; Db.of_real now ])
            parents)
        input.merged_from;
      let text = Option.fold input.text ~none:before.text ~some:(fun text -> safe_text text "text") in
      let due =
        match input.due_at with
        | Keep -> before.due_at
        | Set due -> Option.map (fun due -> Moment.resolve due ~field:"dueAt" context) due
      in
      let weight = edited input.weight ~before:before.weight in
      Option.iter check_weight weight;
      Db.run db "UPDATE soul_traces SET text=?,due_at=?,weight=?,supersedes=? WHERE id=?"
        [
          Db.of_text text;
          Db.of_real_opt due;
          Db.of_real_opt weight;
          Db.of_int_opt supersedes;
          Db.of_int id;
        ];
      finish db id "revise" ~reason:(Some reason) ~now)

(** Settles a trace and starts the next one in its place. *)
let roll ?(state = Trace.Done) ?reason ?at ?text ~next_due db id context =
  Db.transaction db (fun () ->
      let before = Trace.get db id in
      check_supersedes db id;
      ignore
        (settle db id
           { state; reason = Option.value reason ~default:"rolled forward"; at }
           context);
      record db
        {
          text = Option.value text ~default:before.text;
          souls = List.map (fun (link : Trace.link) -> (link.soul_id, link.role)) before.souls;
          tags = before.tags;
          weight = before.weight;
          created_at = None;
          updated_at = None;
          due_at = Some next_due;
          supersedes = Some id;
          merged_from = [];
          reason;
          settlement = None;
          is_import = false;
        }
        context)

(* {1 Compaction} *)

type compaction = { bytes_before : int; bytes_after : int; revisions : int }

let c_id = Db.col 0 "id"
let c_snapshot = Db.col 1 "snapshot"

(** Stores long texts of old snapshots only once. A dry run changes nothing at all. *)
let compact ?(dry_run = false) ?(vacuum = false) db =
  let rows =
    if Schema.has_traces db then
      Db.all db "SELECT id,snapshot FROM soul_trace_revisions ORDER BY id" [] (fun row ->
          (Db.int row c_id, Db.text row c_snapshot))
    else []
  in
  let shorten share snapshot =
    let json = Json.parse snapshot in
    let text = Json.get json "text" in
    if Json.is_text text && Trace.is_long (Json.to_text text) then
      Some (Json.print (Json.record (Json.assign (Json.fields json) "text" (share (Json.to_text text)))))
    else None
  in
  let sum measure = List.fold_left (fun sum row -> sum + measure row) 0 rows in
  let bytes_before = sum (fun (_, snapshot) -> Text.byte_length snapshot) in
  let revisions = List.length rows in
  if dry_run then
    let placeholder _ = Trace.text_reference (Text.repeat "0" 64) in
    let measure (_, snapshot) =
      match shorten placeholder snapshot with
      | Some short -> Text.byte_length short
      | None -> Text.byte_length (Json.print (Json.parse snapshot))
    in
    { bytes_before; bytes_after = sum measure; revisions }
  else
    let bytes_after =
      Db.transaction db (fun () ->
          Schema.install_traces db;
          Db.exec db "DROP TRIGGER trace_revision_no_update";
          let bytes_after =
            sum (fun (id, snapshot) ->
                match shorten (Trace.share_text db) snapshot with
                | None -> Text.byte_length snapshot
                | Some short ->
                    Db.run db "UPDATE soul_trace_revisions SET snapshot=? WHERE id=?"
                      [ Db.of_text short; Db.of_int id ];
                    Text.byte_length short)
          in
          Schema.install_traces db;
          bytes_after)
    in
    if vacuum then Db.exec db "VACUUM";
    { bytes_before; bytes_after; revisions }
