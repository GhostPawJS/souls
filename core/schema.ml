(** Tables, indexes and triggers. Their text is stored in the database, so it stays as it is. *)

let table db name columns =
  Db.exec db ("CREATE TABLE IF NOT EXISTS " ^ name ^ " (" ^ columns ^ ") STRICT")

let index ?(unique = false) db name target =
  Db.exec db
    ("CREATE " ^ (if unique then "UNIQUE " else "") ^ "INDEX IF NOT EXISTS " ^ name ^ " ON " ^ target)

let c_name = Db.col 1 "name"

(** Adds columns that files of early releases lack. *)
let add_columns db table columns =
  let present =
    Db.all db ("PRAGMA table_info(" ^ table ^ ")") [] (fun row -> Db.text row c_name)
  in
  List.iter
    (fun (name, kind) ->
      if not (List.mem name present) then
        Db.exec db ("ALTER TABLE " ^ table ^ " ADD COLUMN " ^ name ^ " " ^ kind))
    columns

let c_one = Db.col 0 "one"

let has db name =
  Db.one db "SELECT 1 AS one FROM sqlite_master WHERE name=?" [ Db.of_text name ] (fun row ->
      Db.int row c_one)
  <> None

let souls db =
  table db "souls"
    " id INTEGER PRIMARY KEY, name TEXT NOT NULL, slug TEXT, essence TEXT NOT NULL, description TEXT NOT NULL, level INTEGER NOT NULL DEFAULT 1 CHECK(level >= 1), created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, deleted_at INTEGER, last_attuned_at INTEGER, CHECK(length(trim(name)) > 0), CHECK(length(trim(essence)) > 0), CHECK(length(trim(description)) > 0) ";
  index db "idx_souls_name" "souls(name) WHERE deleted_at IS NULL" ~unique:true;
  index db "idx_souls_slug" "souls(slug) WHERE slug IS NOT NULL AND deleted_at IS NULL" ~unique:true;
  index db "idx_souls_deleted_at" "souls(deleted_at)";
  add_columns db "souls" [ ("external_id", "TEXT") ];
  index db "idx_souls_external_id" "souls(external_id) WHERE external_id IS NOT NULL" ~unique:true

let settings db =
  Db.exec db
    "CREATE TABLE IF NOT EXISTS souls_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL) STRICT"

let traits db =
  table db "soul_traits"
    " id INTEGER PRIMARY KEY, soul_id INTEGER NOT NULL REFERENCES souls(id), principle TEXT NOT NULL, provenance TEXT NOT NULL, generation INTEGER NOT NULL CHECK(generation >= 1), status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active', 'consolidated', 'promoted', 'reverted')), merged_into INTEGER REFERENCES soul_traits(id), created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, CHECK(length(trim(principle)) > 0), CHECK(length(trim(provenance)) > 0) ";
  index db "idx_soul_traits_soul_id" "soul_traits(soul_id)";
  index db "idx_soul_traits_status" "soul_traits(soul_id, status)";
  index db "idx_soul_traits_merged_into" "soul_traits(merged_into) WHERE merged_into IS NOT NULL"

let levels db =
  table db "soul_levels"
    " id INTEGER PRIMARY KEY, soul_id INTEGER NOT NULL REFERENCES souls(id), level INTEGER NOT NULL CHECK(level >= 2), essence_before TEXT NOT NULL, essence_after TEXT NOT NULL, traits_consolidated TEXT NOT NULL DEFAULT '[]', traits_promoted TEXT NOT NULL DEFAULT '[]', traits_carried TEXT NOT NULL DEFAULT '[]', traits_merged TEXT NOT NULL DEFAULT '[]', created_at INTEGER NOT NULL ";
  index db "idx_soul_levels_soul_id" "soul_levels(soul_id)";
  index db "idx_soul_levels_soul_level" "soul_levels(soul_id, level)";
  add_columns db "soul_levels" [ ("faded_shard_ids", "TEXT"); ("state_before", "TEXT") ]

let shards db =
  table db "soul_shards"
    " id INTEGER PRIMARY KEY, content TEXT NOT NULL, source TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending', 'faded')), sealed INTEGER NOT NULL DEFAULT 0 CHECK(sealed IN (0, 1)), created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, CHECK(length(trim(content)) > 0), CHECK(length(trim(source)) > 0) ";
  table db "shard_souls"
    " shard_id INTEGER NOT NULL REFERENCES soul_shards(id), soul_id INTEGER NOT NULL REFERENCES souls(id), PRIMARY KEY (shard_id, soul_id) ";
  table db "shard_citations"
    " shard_id INTEGER NOT NULL REFERENCES soul_shards(id), trait_id INTEGER NOT NULL REFERENCES soul_traits(id), PRIMARY KEY (shard_id, trait_id) ";
  table db "shard_tags"
    " shard_id INTEGER NOT NULL REFERENCES soul_shards(id), tag TEXT NOT NULL, PRIMARY KEY (shard_id, tag) ";
  index db "idx_shards_pending" "soul_shards(status, sealed, created_at) WHERE status = 'pending'";
  index db "idx_shard_souls_soul" "shard_souls(soul_id)";
  index db "idx_shard_citations_shard" "shard_citations(shard_id)";
  index db "idx_shard_citations_trait" "shard_citations(trait_id)";
  index db "idx_shard_tags_shard" "shard_tags(shard_id)";
  index db "idx_shard_tags_tag" "shard_tags(tag)";
  add_columns db "shard_citations" [ ("created_at", "INTEGER") ];
  add_columns db "soul_shards"
    [
      ("withdrawn_at", "INTEGER");
      ("withdrawal_reason", "TEXT");
      ("superseded_by", "INTEGER REFERENCES soul_shards(id)");
      ("occurred_at", "INTEGER");
      ("inserted_at", "INTEGER");
      ("idempotency_key", "TEXT");
      ("ref", "TEXT");
    ];
  index db "idx_shard_idempotency" "soul_shards(idempotency_key) WHERE idempotency_key IS NOT NULL"
    ~unique:true

(* The tabs are part of what the first release stored. *)
let shard_search db =
  Db.exec db
    "\n\t\tCREATE VIRTUAL TABLE IF NOT EXISTS shard_fts USING fts5(\n\t\t\tcontent,\n\t\t\tcontent='soul_shards',\n\t\t\tcontent_rowid='id'\n\t\t)\n\t";
  let trigger name event body =
    Db.exec db
      ("\n\t\tCREATE TRIGGER IF NOT EXISTS shard_fts_after_" ^ name ^ "\n\t\tAFTER " ^ event
     ^ " ON soul_shards BEGIN\n" ^ body ^ "\t\tEND\n\t")
  in
  let add = "\t\t\tINSERT INTO shard_fts(rowid, content) VALUES (new.id, new.content);\n" in
  let remove =
    "\t\t\tINSERT INTO shard_fts(shard_fts, rowid, content) VALUES ('delete', old.id, old.content);\n"
  in
  trigger "insert" "INSERT" add;
  trigger "update" "UPDATE" (remove ^ add);
  trigger "delete" "DELETE" remove

let revisions db =
  table db "soul_revisions"
    "id INTEGER PRIMARY KEY AUTOINCREMENT, entity TEXT NOT NULL CHECK(entity IN ('trait','essence')), entity_id INTEGER NOT NULL, soul_id INTEGER NOT NULL REFERENCES souls(id), old_text TEXT, new_text TEXT NOT NULL, reason TEXT, operator TEXT, created_at INTEGER NOT NULL";
  table db "soul_revision_shards"
    "revision_id INTEGER NOT NULL REFERENCES soul_revisions(id), shard_id INTEGER NOT NULL REFERENCES soul_shards(id), PRIMARY KEY(revision_id,shard_id)";
  index db "idx_revisions_soul" "soul_revisions(soul_id, id)"

let publications db =
  table db "soul_publications"
    "id INTEGER PRIMARY KEY, soul_id INTEGER NOT NULL REFERENCES souls(id), path TEXT NOT NULL, marker TEXT NOT NULL, file_hash TEXT NOT NULL, block_hash TEXT NOT NULL, created_at INTEGER NOT NULL";
  table db "soul_reviews"
    "id INTEGER PRIMARY KEY, soul_id INTEGER NOT NULL REFERENCES souls(id), reason TEXT, created_at INTEGER NOT NULL"

(** Everything but the traces, which come with the first trace. *)
let install db =
  souls db;
  settings db;
  traits db;
  levels db;
  shards db;
  shard_search db;
  revisions db;
  publications db

(** What {!install} creates. *)
let objects =
  [
    "souls"; "idx_souls_name"; "idx_souls_slug"; "idx_souls_deleted_at"; "idx_souls_external_id";
    "souls_settings"; "soul_traits"; "idx_soul_traits_soul_id"; "idx_soul_traits_status";
    "idx_soul_traits_merged_into"; "soul_levels"; "idx_soul_levels_soul_id";
    "idx_soul_levels_soul_level"; "soul_shards"; "shard_souls"; "shard_citations"; "shard_tags";
    "idx_shards_pending"; "idx_shard_souls_soul"; "idx_shard_citations_shard";
    "idx_shard_citations_trait"; "idx_shard_tags_shard"; "idx_shard_tags_tag";
    "idx_shard_idempotency"; "shard_fts"; "shard_fts_after_insert"; "shard_fts_after_update";
    "shard_fts_after_delete"; "soul_revisions"; "soul_revision_shards"; "idx_revisions_soul";
    "soul_publications"; "soul_reviews";
  ]

let count_objects =
  "SELECT count(*) AS one FROM sqlite_master WHERE name IN ('" ^ Text.concat "','" objects ^ "')"

(** The columns that files of early releases lack. *)
let late_columns =
  "SELECT external_id, faded_shard_ids, state_before, shard_citations.created_at, withdrawn_at, \
   withdrawal_reason, superseded_by, occurred_at, inserted_at, idempotency_key, ref FROM souls, \
   soul_levels, shard_citations, soul_shards LIMIT 0"

(** Whether {!install} has nothing to do; finding out is far quicker than letting it try. *)
let is_current db =
  Db.one db count_objects [] (fun row -> Db.int row c_one) = Some (List.length objects)
  && match Db.check db late_columns with () -> true | exception error when not (Fault.is_foreign error) -> false

(* {1 Traces} *)

let trace_search db =
  let update =
    "\n\
     CREATE TRIGGER IF NOT EXISTS trace_fts_insert AFTER INSERT ON soul_traces BEGIN\n\
     INSERT INTO soul_traces_fts(rowid,text,settle_reason) VALUES(new.id,new.text,new.settle_reason);\n\
     END;\n\
     CREATE TRIGGER IF NOT EXISTS trace_fts_update AFTER UPDATE OF text,settle_reason ON soul_traces BEGIN\n\
     INSERT INTO soul_traces_fts(soul_traces_fts,rowid,text,settle_reason) VALUES('delete',old.id,old.text,old.settle_reason);\n\
     INSERT INTO soul_traces_fts(rowid,text,settle_reason) VALUES(new.id,new.text,new.settle_reason);\n\
     END;\n"
  in
  if has db "soul_traces_fts" then Db.exec db update
  else
    match
      Db.exec db
        "CREATE VIRTUAL TABLE soul_traces_fts USING fts5(text, settle_reason, content='soul_traces', content_rowid='id')"
    with
    | () ->
        Db.exec db update;
        Db.exec db "INSERT INTO soul_traces_fts(soul_traces_fts) VALUES('rebuild')"
    (* Without the module, searches look for substrings. *)
    | exception error when not (Fault.is_foreign error) -> ()

(** States are 0 open, 1 done and 2 dropped; roles 0 owner, 1 counterpart and 2 subject. Traces are
    never deleted, and their revisions only ever added. *)
let install_traces db =
  table db "soul_trace_texts" "hash TEXT PRIMARY KEY, text TEXT NOT NULL";
  table db "soul_trace_merges"
    "trace_id INTEGER NOT NULL REFERENCES soul_traces(id), parent_id INTEGER NOT NULL REFERENCES soul_traces(id), created_at INTEGER NOT NULL, PRIMARY KEY(trace_id,parent_id)";
  index db "idx_trace_merge_parent" "soul_trace_merges(parent_id)" ~unique:true;
  table db "soul_traces"
    " id INTEGER PRIMARY KEY, text TEXT NOT NULL CHECK (length(trim(text)) > 0), state INTEGER NOT NULL DEFAULT 0 CHECK (state IN (0, 1, 2)), weight REAL CHECK (weight IS NULL OR (weight >= 0 AND weight <= 1)), created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, due_at INTEGER, settled_at INTEGER, settle_reason TEXT, supersedes INTEGER REFERENCES soul_traces(id), revision INTEGER NOT NULL DEFAULT 1, CHECK ((state = 0 AND settled_at IS NULL AND settle_reason IS NULL) OR (state IN (1, 2) AND settled_at IS NOT NULL AND settle_reason IS NOT NULL AND length(trim(settle_reason)) > 0)) ";
  index db "idx_trace_supersedes" "soul_traces(supersedes) WHERE supersedes IS NOT NULL" ~unique:true;
  table db "soul_trace_souls"
    " trace_id INTEGER NOT NULL REFERENCES soul_traces(id), soul_id INTEGER NOT NULL REFERENCES souls(id), role INTEGER NOT NULL CHECK (role IN (0, 1, 2)), created_at INTEGER NOT NULL, PRIMARY KEY (trace_id, soul_id, role) ";
  table db "soul_trace_tags"
    " trace_id INTEGER NOT NULL REFERENCES soul_traces(id), tag TEXT NOT NULL, PRIMARY KEY (trace_id, tag) ";
  table db "soul_trace_revisions"
    " id INTEGER PRIMARY KEY AUTOINCREMENT, trace_id INTEGER NOT NULL REFERENCES soul_traces(id), revision INTEGER NOT NULL, kind TEXT NOT NULL, snapshot TEXT NOT NULL, reason TEXT, created_at INTEGER NOT NULL, UNIQUE (trace_id, revision) ";
  table db "shard_traces"
    " shard_id INTEGER NOT NULL REFERENCES soul_shards(id), trace_id INTEGER NOT NULL REFERENCES soul_traces(id), created_at INTEGER NOT NULL, PRIMARY KEY (shard_id, trace_id) ";
  index db "idx_trace_soul_role" "soul_trace_souls(soul_id, role)";
  index db "idx_trace_state_due" "soul_traces(state, due_at)";
  index db "idx_trace_updated" "soul_traces(updated_at)";
  index db "idx_trace_revision_created" "soul_trace_revisions(created_at)";
  index db "idx_trace_tag" "soul_trace_tags(tag)";
  index db "idx_shard_trace" "shard_traces(trace_id)";
  Db.exec db
    "CREATE TRIGGER IF NOT EXISTS trace_revision_no_update BEFORE UPDATE ON soul_trace_revisions BEGIN SELECT RAISE(ABORT, 'Trace revisions are append-only');\n\
     END;\n\
     CREATE TRIGGER IF NOT EXISTS trace_revision_no_delete BEFORE DELETE ON soul_trace_revisions BEGIN SELECT RAISE(ABORT, 'Trace revisions are append-only');\n\
     END;\n\
     CREATE TRIGGER IF NOT EXISTS trace_no_delete BEFORE DELETE ON soul_traces BEGIN SELECT RAISE(ABORT, 'Traces cannot be deleted');\n\
     END;";
  trace_search db

(** Whether there may be traces at all. *)
let has_traces db =
  Db.one db
    "SELECT count(*) AS one FROM sqlite_master WHERE type = 'table' AND name IN ('soul_traces','soul_trace_souls','soul_trace_tags','soul_trace_revisions','shard_traces')"
    [] (fun row -> Db.int row c_one)
  = Some 5
