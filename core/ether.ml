(** A catalogue of prompts from public collections, in a database of its own if that is wanted. *)

type source = {
  id : string;
  kind : string;
  url : string;
  label : string;
  etag : string option;
  last_fetched_at : float option;
  entry_count : int;
}

type entry = {
  id : int;
  source_id : string;
  external_id : string;
  name : string;
  description : string;
  content : string;
  category : string option;
  tags : string list;
  metadata : Json.t;  (** or null *)
  fetched_at : float;
}

(* {1 Tables} *)

let install db =
  Schema.table db "ether_sources"
    " id TEXT PRIMARY KEY, kind TEXT NOT NULL, url TEXT NOT NULL, label TEXT NOT NULL, etag TEXT, last_fetched_at INTEGER, entry_count INTEGER DEFAULT 0 ";
  Schema.table db "ether_entries"
    " id INTEGER PRIMARY KEY AUTOINCREMENT, source_id TEXT NOT NULL REFERENCES ether_sources(id), external_id TEXT NOT NULL, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', content TEXT NOT NULL, category TEXT, tags TEXT, metadata TEXT, fetched_at INTEGER NOT NULL, UNIQUE(source_id, external_id) ";
  Schema.index db "idx_ether_entries_source" "ether_entries(source_id)";
  Db.exec db
    "\n\t\tCREATE VIRTUAL TABLE IF NOT EXISTS ether_fts USING fts5(\n\t\t\tname, description, content, tags,\n\t\t\tcontent='ether_entries', content_rowid='id'\n\t\t)\n\t"

(** Opens a file for the catalogue alone. *)
let open_ path =
  let db = Db.open_ path in
  Db.exec db "PRAGMA busy_timeout=5000";
  if path <> "" && path <> ":memory:" then Db.exec db "PRAGMA journal_mode=WAL";
  install db;
  db

(* The table has no triggers, so whoever changes entries rebuilds the index. *)
let rebuild_search db = Db.exec db "INSERT INTO ether_fts(ether_fts) VALUES('rebuild')"

(* {1 Sources} *)

let github = "https://raw.githubusercontent.com/"

(** Sources as they are registered, never fetched. *)
let make id kind url label =
  { id; kind; url; label; etag = None; last_fetched_at = None; entry_count = 0 }

let awesome_prompts =
  make "awesome-chatgpt-prompts" "github-csv"
    (github ^ "f/awesome-chatgpt-prompts/main/prompts.csv")
    "Awesome ChatGPT Prompts"

let rosehill_library =
  make "rosehill-system-prompts" "github-json"
    (github ^ "danielrosehill/System-Prompt-Library/main/index/index.json")
    "System Prompt Library (Rosehill)"

let known_sources = [ awesome_prompts; rosehill_library ]
let source_columns = "id, kind, url, label, etag, last_fetched_at, entry_count"

let source_of_row row =
  {
    id = Db.text row (Db.col 0 "id");
    kind = Db.text row (Db.col 1 "kind");
    url = Db.text row (Db.col 2 "url");
    label = Db.text row (Db.col 3 "label");
    etag = Db.text_opt row (Db.col 4 "etag");
    last_fetched_at = Db.real_opt row (Db.col 5 "last_fetched_at");
    entry_count = Db.int row (Db.col 6 "entry_count");
  }

let sources db =
  Db.all db ("SELECT " ^ source_columns ^ " FROM ether_sources ORDER BY id ASC") [] source_of_row

let source db id =
  Db.one db
    ("SELECT " ^ source_columns ^ " FROM ether_sources WHERE id = ?")
    [ Db.of_text id ] source_of_row

let demand_source db id =
  match source db id with
  | Some source -> source
  | None -> Fault.raise_ Ether_not_found ("Source \"" ^ id ^ "\" not found.")

(** Adds a source unless its id is known already. *)
let register db (source : source) =
  if Text.is_blank source.id then Fault.raise_ Ether "Source id must be a non-empty string.";
  if Text.is_blank source.url then Fault.raise_ Ether "Source url must be a non-empty string.";
  Db.run db "INSERT OR IGNORE INTO ether_sources (id, kind, url, label) VALUES (?, ?, ?, ?)"
    (List.map Db.of_text [ source.id; source.kind; source.url; source.label ])

let register_known db = List.iter (register db) known_sources

let remove_source db id =
  ignore (demand_source db id);
  Db.run db "DELETE FROM ether_entries WHERE source_id = ?" [ Db.of_text id ];
  Db.run db "DELETE FROM ether_sources WHERE id = ?" [ Db.of_text id ];
  try rebuild_search db with error when Fault.is_own error -> ()

(* {1 Entries} *)

let count ?source_id db =
  let read row = Db.int row (Db.col 0 "cnt") in
  Option.value ~default:0
    (match source_id with
    | None -> Db.one db "SELECT COUNT(*) AS cnt FROM ether_entries" [] read
    | Some id ->
        Db.one db "SELECT COUNT(*) AS cnt FROM ether_entries WHERE source_id = ?" [ Db.of_text id ]
          read)

(** Tags are stored with commas between them. *)
let tags_of = function
  | None | Some "" -> []
  | Some tags -> List.map Text.trim (Text.split_on "," tags)

let metadata_of = function
  | None | Some "" -> Json.null
  | Some text -> ( try Json.parse text with error when Fault.is_own error -> Json.null)

let entry db id =
  Db.one db
    "SELECT id, source_id, external_id, name, description, content, category, tags, metadata, fetched_at FROM ether_entries WHERE id = ?"
    [ Db.of_int id ]
    (fun row ->
      {
        id = Db.int row (Db.col 0 "id");
        source_id = Db.text row (Db.col 1 "source_id");
        external_id = Db.text row (Db.col 2 "external_id");
        name = Db.text row (Db.col 3 "name");
        description = Db.text row (Db.col 4 "description");
        content = Db.text row (Db.col 5 "content");
        category = Db.text_opt row (Db.col 6 "category");
        tags = tags_of (Db.text_opt row (Db.col 7 "tags"));
        metadata = metadata_of (Db.text_opt row (Db.col 8 "metadata"));
        fetched_at = Db.real row (Db.col 9 "fetched_at");
      })

(* {1 Searching} *)

type found = {
  id : int;
  source_id : string;
  name : string;
  description : string;
  content : string;
  category : string option;
  tags : string list;
  rank : float;
}

let found_of_row row =
  {
    id = Db.int row (Db.col 0 "id");
    source_id = Db.text row (Db.col 1 "source_id");
    name = Db.text row (Db.col 2 "name");
    description = Db.text row (Db.col 3 "description");
    content = Db.text row (Db.col 4 "content");
    category = Db.text_opt row (Db.col 5 "category");
    tags = tags_of (Db.text_opt row (Db.col 6 "tags"));
    rank = Db.real row (Db.col 7 "rank");
  }

(** The best entries for a full-text query, or those that contain a text that is none. *)
let search ?source_id ?category ?(limit = 50.) db query =
  let query = Text.trim query in
  let columns = "SELECT e.id, e.source_id, e.name, e.description, e.content, e.category, e.tags, " in
  let filter name = function
    | None | Some "" -> ("", [])
    | Some value -> (" AND e." ^ name ^ " = ?", [ Db.of_text value ])
  in
  let of_source, source = filter "source_id" source_id in
  let in_category, category = filter "category" category in
  let run tables order params =
    Db.all db
      (columns ^ tables ^ of_source ^ in_category ^ " ORDER BY " ^ order ^ " LIMIT "
     ^ Num.to_string limit)
      (params @ source @ category)
      found_of_row
  in
  if Text.unit_count query < 2 then []
  else
    match
      run
        "fts.rank FROM ether_fts fts JOIN ether_entries e ON e.id = fts.rowid WHERE ether_fts MATCH ?"
        "fts.rank" [ Db.of_text query ]
    with
    | found -> found
    | exception error when Fault.is_own error ->
        let like = Db.of_text ("%" ^ query ^ "%") in
        run
          "0 AS rank FROM ether_entries e WHERE (e.name LIKE ? OR e.description LIKE ? OR e.content LIKE ?)"
          "e.name ASC" [ like; like; like ]

(* {1 Souls} *)

let longest_description = 200

(** Creates a soul from a prompt, whose beginning describes it if nothing else does. *)
let manifest ?name ?description ?slug db ~entry_name ~entry_description ~content ~now =
  let name = Text.trim (Option.value name ~default:entry_name) in
  let description =
    match Text.trim (Option.value description ~default:entry_description) with
    | "" when Text.unit_count content > longest_description ->
        Text.first longest_description content ^ "..."
    | "" -> content
    | description -> description
  in
  if name = "" then Fault.raise_ Ether "Cannot manifest a soul without a name.";
  if content = "" then Fault.raise_ Ether "Cannot manifest a soul without essence (content).";
  Soul.create db { name; slug; essence = content; description; external_id = None } ~now
