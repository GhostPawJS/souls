(** Traces: commitments between souls. They are never deleted, and every change is on record. *)

type state = Open | Done | Dropped
type role = Owner | Counterpart | Subject

type link = {
  soul_id : int;
  name : string;
  slug : string option;
  role : role;
  linked_at : float;
}

type t = {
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

let state_name = function Open -> "open" | Done -> "done" | Dropped -> "dropped"
let state_code = function Open -> 0 | Done -> 1 | Dropped -> 2
let state_of_code = function 0 -> Open | 1 -> Done | _ -> Dropped

let state = function
  | "open" -> Open
  | "done" -> Done
  | "dropped" -> Dropped
  | _ -> Fault.raise_ Validation "state must be open|done|dropped"

let role_name = function Owner -> "owner" | Counterpart -> "counterpart" | Subject -> "subject"
let role_code = function Owner -> 0 | Counterpart -> 1 | Subject -> 2
let role_of_code = function 0 -> Owner | 1 -> Counterpart | _ -> Subject

(* {1 JSON} — stored with every revision, so the order of the fields is part of the data. *)

let nullable encode = function Some value -> encode value | None -> Json.null

let link_json link =
  Json.record
    ([ ("soulId", Json.int link.soul_id); ("name", Json.text link.name) ]
    @ (match link.slug with Some slug when slug <> "" -> [ ("slug", Json.text slug) ] | _ -> [])
    @ [ ("role", Json.text (role_name link.role)); ("createdAt", Json.number link.linked_at) ])

(** The fields, with something else in the place of the text if need be. *)
let fields ?text trace =
  [
    ("id", Json.int trace.id);
    ("text", Option.value text ~default:(Json.text trace.text));
    ("state", Json.text (state_name trace.state));
    ("weight", nullable Json.number trace.weight);
    ("createdAt", Json.number trace.created_at);
    ("updatedAt", Json.number trace.updated_at);
    ("dueAt", nullable Json.number trace.due_at);
    ("settledAt", nullable Json.number trace.settled_at);
    ("settleReason", nullable Json.text trace.settle_reason);
    ("supersedes", nullable Json.int trace.supersedes);
    ("revision", Json.int trace.revision);
    ("mergedFrom", Json.list Json.int trace.merged_from);
    ("souls", Json.list link_json trace.souls);
    ("tags", Json.list Json.text trace.tags);
  ]

let to_json trace = Json.record (fields trace)

(* {1 Rows} *)

let columns =
  "t.id AS id,t.text AS text,t.state AS state,t.weight AS weight,t.created_at AS created_at,t.updated_at AS updated_at,t.due_at AS due_at,t.settled_at AS settled_at,t.settle_reason AS settle_reason,t.supersedes AS supersedes,t.revision AS revision"

let c_id = Db.col 0 "id"
let c_text = Db.col 1 "text"
let c_state = Db.col 2 "state"
let c_weight = Db.col 3 "weight"
let c_created_at = Db.col 4 "created_at"
let c_updated_at = Db.col 5 "updated_at"
let c_due_at = Db.col 6 "due_at"
let c_settled_at = Db.col 7 "settled_at"
let c_settle_reason = Db.col 8 "settle_reason"
let c_supersedes = Db.col 9 "supersedes"
let c_revision = Db.col 10 "revision"

let of_row row =
  {
    id = Db.int row c_id;
    text = Db.text row c_text;
    state = state_of_code (Db.int row c_state);
    weight = Db.real_opt row c_weight;
    created_at = Db.real row c_created_at;
    updated_at = Db.real row c_updated_at;
    due_at = Db.real_opt row c_due_at;
    settled_at = Db.real_opt row c_settled_at;
    settle_reason = Db.text_opt row c_settle_reason;
    supersedes = Db.int_opt row c_supersedes;
    revision = Db.int row c_revision;
    merged_from = [];
    souls = [];
    tags = [];
  }

let link_of_row row =
  {
    soul_id = Db.int row (Db.col 0 "soul_id");
    role = role_of_code (Db.int row (Db.col 1 "role"));
    linked_at = Db.real row (Db.col 2 "created_at");
    name = Db.text row (Db.col 3 "name");
    slug = Db.text_opt row (Db.col 4 "slug");
  }

(** Whether traces can be merged; files of early releases lack the table. *)
let has_merges db = Schema.has db "soul_trace_merges"

(** Adds what other tables know about a trace. *)
let complete db ~has_merges trace =
  let id = [ Db.of_int trace.id ] in
  {
    trace with
    merged_from =
      (if has_merges then
         Db.all db "SELECT parent_id FROM soul_trace_merges WHERE trace_id=? ORDER BY parent_id" id
           (fun row -> Db.int row (Db.col 0 "parent_id"))
       else []);
    souls =
      Db.all db
        "SELECT l.soul_id AS soul_id,l.role AS role,l.created_at AS created_at,s.name AS name,s.slug AS slug FROM soul_trace_souls l JOIN souls s ON s.id=l.soul_id WHERE trace_id=? ORDER BY soul_id,role"
        id link_of_row;
    tags =
      Db.all db "SELECT tag FROM soul_trace_tags WHERE trace_id=? ORDER BY tag" id (fun row ->
          Db.text row (Db.col 0 "tag"));
  }

let complete_all db traces =
  match traces with
  | [] -> []
  | _ ->
      let has_merges = has_merges db in
      List.map (complete db ~has_merges) traces

(** For databases that are known to have the tables. *)
let read db id =
  Option.map
    (complete db ~has_merges:(has_merges db))
    (Db.one db ("SELECT " ^ columns ^ " FROM soul_traces t WHERE t.id=?") [ Db.of_int id ] of_row)

let find db id = if Schema.has_traces db then read db id else None
let missing id = Fault.raise_ Not_found ("Trace #" ^ Num.show id ^ " not found")
let get db id = match find db id with Some trace -> trace | None -> missing id

(** The traces that a shard gives as its backing, with their states. *)
let behind_shard db shard_id =
  if not (Schema.has_traces db) then []
  else
    Db.all db
      "SELECT t.id AS id,t.state AS state FROM soul_traces t JOIN shard_traces st ON st.trace_id=t.id WHERE st.shard_id=? ORDER BY t.id"
      [ Db.of_int shard_id ]
      (fun row -> (Db.int row (Db.col 0 "id"), state_of_code (Db.int row (Db.col 1 "state"))))

(* {1 Succession} — a trace can take the place of others; the last one is the head. *)

(** Whether [t] in a query has no successor. *)
let is_head ~has_merges =
  "NOT EXISTS (SELECT 1 FROM soul_traces next WHERE next.supersedes=t.id)"
  ^
  if has_merges then " AND NOT EXISTS (SELECT 1 FROM soul_trace_merges next WHERE next.parent_id=t.id)"
  else ""

(** Everything a trace took the place of, by distance, itself included. *)
let ancestors ~has_merges =
  "WITH RECURSIVE chain(id,depth) AS (SELECT ?,0 UNION ALL SELECT t.supersedes,c.depth+1 FROM chain c JOIN soul_traces t ON t.id=c.id WHERE t.supersedes IS NOT NULL AND c.depth<1000"
  ^ (if has_merges then
       " UNION ALL SELECT m.parent_id,c.depth+1 FROM chain c JOIN soul_trace_merges m ON m.trace_id=c.id WHERE c.depth<1000"
     else "")
  ^ ")"

(** The end of the line of successors, by distance. *)
let successors ~has_merges =
  "WITH RECURSIVE chain(id,depth) AS (SELECT id,0 FROM soul_traces WHERE id=? UNION ALL SELECT t.id,c.depth+1 FROM chain c JOIN soul_traces t ON t.supersedes=c.id WHERE c.depth<1000"
  ^ (if has_merges then
       " UNION ALL SELECT m.trace_id,c.depth+1 FROM chain c JOIN soul_trace_merges m ON m.parent_id=c.id WHERE c.depth<1000"
     else "")
  ^ ")"

(* {1 Revisions} *)

(** From this length on, texts are stored once for all revisions. *)
let long = 256

let is_long text = Text.unit_count text >= long
let text_reference hash = Json.record [ ("traceTextHash", Json.text hash) ]

let share_text db text =
  let hash = Sha256.hex text in
  Db.run db "INSERT OR IGNORE INTO soul_trace_texts VALUES (?,?)" [ Db.of_text hash; Db.of_text text ];
  text_reference hash

(** Puts the trace as it is now on record. *)
let keep_revision db trace kind ~reason ~now =
  let snapshot =
    if is_long trace.text then Json.record (fields trace ~text:(share_text db trace.text))
    else to_json trace
  in
  Db.run db
    "INSERT INTO soul_trace_revisions(trace_id,revision,kind,snapshot,reason,created_at) VALUES (?,?,?,?,?,?)"
    [
      Db.of_int trace.id;
      Db.of_int trace.revision;
      Db.of_text kind;
      Db.of_text (Json.print snapshot);
      Db.of_text_opt reason;
      Db.of_real now;
    ]

type revision = {
  id : int;
  trace_id : int;
  number : int;
  kind : string;
  snapshot : Json.t;
  reason : string option;
  created_at : float;
}

let read_snapshot db snapshot =
  let snapshot = Json.parse snapshot in
  let hash = Json.get (Json.get snapshot "text") "traceTextHash" in
  if not (Json.is_text hash && Json.to_text hash <> "") then snapshot
  else
    match
      Db.one db "SELECT text FROM soul_trace_texts WHERE hash=?" [ Db.of_text (Json.to_text hash) ]
        (fun row -> Db.text row (Db.col 0 "text"))
    with
    | None -> Fault.other "Missing trace snapshot text"
    | Some text -> Json.record (Json.assign (Json.fields snapshot) "text" (Json.text text))

let history db id =
  if not (Schema.has_traces db) then []
  else
    Db.all db
      "SELECT id,trace_id,revision,kind,snapshot,reason,created_at FROM soul_trace_revisions WHERE trace_id=? ORDER BY revision"
      [ Db.of_int id ]
      (fun row ->
        {
          id = Db.int row (Db.col 0 "id");
          trace_id = Db.int row (Db.col 1 "trace_id");
          number = Db.int row (Db.col 2 "revision");
          kind = Db.text row (Db.col 3 "kind");
          snapshot = Json.text (Db.text row (Db.col 4 "snapshot"));
          reason = Db.text_opt row (Db.col 5 "reason");
          created_at = Db.real row (Db.col 6 "created_at");
        })
    |> List.map (fun revision ->
           { revision with snapshot = read_snapshot db (Json.to_text revision.snapshot) })
