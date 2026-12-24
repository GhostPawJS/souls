(** The [ether] namespace of the npm package. *)

let text = Json.text
let num = Json.number
let nullable = Codec.nullable

(* {1 Sources} *)

let input (source : Ether.source) =
  [
    ("id", text source.id);
    ("kind", text source.kind);
    ("url", text source.url);
    ("label", text source.label);
  ]

let _AWESOME_PROMPTS = Json.record (input Ether.awesome_prompts)
let _ROSEHILL_LIBRARY = Json.record (input Ether.rosehill_library)
let _ALL_KNOWN_SOURCES = Json.list Fun.id [ _AWESOME_PROMPTS; _ROSEHILL_LIBRARY ]

let source (s : Ether.source) =
  Json.record
    (input s
    @ [
        ("etag", nullable text s.etag);
        ("lastFetchedAt", nullable num s.last_fetched_at);
        ("entryCount", Json.int s.entry_count);
      ])

let initEtherTables = Ether.install
let listSources db = Json.list source (Ether.sources db)
let getSource db id = Given.found source (Ether.source db id)
let registerDefaults = Ether.register_known
let removeSource = Ether.remove_source

let register db source =
  let field name = Input.the_text name source in
  (* SQLite refuses what is missing here, and passes over what is [null]. *)
  let as_given name = Json.to_text (Json.get source name) in
  Ether.register db (Ether.make (field "id") (as_given "kind") (field "url") (as_given "label"))

(* {1 Entries} *)

let countEntries db source_id =
  Json.int
    (match Input.text "id" (Json.record [ ("id", source_id) ]) with
    | None | Some "" -> Ether.count db
    | Some source_id -> Ether.count db ~source_id)

let tags = Json.list text

let entry (e : Ether.entry) =
  Json.record
    [
      ("id", Json.int e.id);
      ("sourceId", text e.source_id);
      ("externalId", text e.external_id);
      ("name", text e.name);
      ("description", text e.description);
      ("content", text e.content);
      ("category", nullable text e.category);
      ("tags", tags e.tags);
      ("metadata", e.metadata);
      ("fetchedAt", num e.fetched_at);
    ]

let getEntry db id = Given.found entry (Ether.entry db id)

(** An entry from a row that the caller has read. *)
let mapEntryRow row =
  let get = Json.get row in
  Json.record
    [
      ("id", get "id");
      ("sourceId", get "source_id");
      ("externalId", get "external_id");
      ("name", get "name");
      ("description", get "description");
      ("content", get "content");
      ("category", get "category");
      ("tags", tags (Ether.tags_of (Input.text "tags" row)));
      ("metadata", Ether.metadata_of (Input.text "metadata" row));
      ("fetchedAt", get "fetched_at");
    ]

let search db query options =
  Json.list
    (fun (f : Ether.found) ->
      Json.record
        [
          ("id", Json.int f.id);
          ("sourceId", text f.source_id);
          ("name", text f.name);
          ("description", text f.description);
          ("content", text f.content);
          ("category", nullable text f.category);
          ("tags", tags f.tags);
          ("rank", num f.rank);
        ])
    (Ether.search db query
       ?source_id:(Input.text "sourceId" options)
       ?category:(Input.text "category" options)
       ?limit:(Input.number "limit" options))

let manifest db entry options =
  Codec.soul
    (Ether.manifest db
       ~entry_name:(Input.the_text "name" entry)
       ~entry_description:(Json.to_text (Json.get entry "description"))
       ~content:(Input.the_text "content" entry)
       ?name:(Input.text "name" options)
       ?description:(Input.text "description" options)
       ?slug:(Input.text "slug" options) ~now:(Input.now options))

(* {1 Files} *)

let parsed entries =
  Json.list
    (fun (e : Ether_format.entry) ->
      let maybe = function Some value -> text value | None -> Json.undefined in
      Json.record
        [
          ("externalId", text e.external_id);
          ("name", text e.name);
          ("description", text e.description);
          ("content", text e.content);
          ("category", maybe e.category);
          ("tags", Json.undefined);
          ("metadata", maybe e.metadata);
        ])
    entries

let parseCsvSource file = parsed (Ether_format.of_csv file)
let parseJsonSource file = parsed (Ether_format.of_json file)

(* {1 The network} *)

(** Starts the work as an async function does: whatever it raises rejects the promise. *)
let start : (unit -> 'a Js.Promise.t) -> 'a Js.Promise.t = [%mel.raw "async run => run()"]

let run task encode =
  start (fun () ->
      Js.Promise.then_ (fun value -> Js.Promise.resolve (encode value)) (Http.run (task ())))

let refreshed (r : Ether_refresh.result) =
  Json.record
    [
      ("sourceId", text r.source_id);
      ("entriesWritten", Json.int r.entries_written);
      ("skipped", Json.boolean r.is_skipped);
      ("durationMs", num r.duration);
    ]

let fetchText url options =
  run
    (fun () ->
      Ether_refresh.fetch url ?etag:(Input.text "etag" options)
        ?timeout:(Input.number "timeoutMs" options))
    (fun (response : Task.response) ->
      Json.record
        [
          ("body", text response.body);
          ("etag", nullable text response.etag);
          ("status", Json.int response.status);
        ])

let refreshSource db id options =
  run (fun () -> Ether_refresh.source db id ?timeout:(Input.number "timeoutMs" options)) refreshed

let refreshAll db options =
  run
    (fun () -> Ether_refresh.all db ?timeout:(Input.number "timeoutMs" options))
    (fun results ->
      let written = List.map (fun (r : Ether_refresh.result) -> r.entries_written) results in
      Json.record
        [
          ("results", Json.list refreshed results);
          ("totalEntries", Json.int (List.fold_left ( + ) 0 written));
        ])
