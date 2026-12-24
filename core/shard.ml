(** Shards: single observations, the evidence that traits grow from. *)

type t = {
  id : int;
  withdrawn_at : float option;
  withdrawal_reason : string option;
  superseded_by : int option;
  inserted_at : float option;
  occurred_at : float option;
  idempotency_key : string option;
  ref_ : string option;
  content : string;
  source : string;
  is_faded : bool;
  is_sealed : bool;
  soul_ids : int list;
  trait_ids : int list;
  tags : string list;
  created_at : float;
  updated_at : float;
}

(* {1 Rows} *)

(* Lists come along as JSON, which spares three queries for each row. *)
let columns =
  "ss.id AS id,ss.withdrawn_at AS withdrawn_at,ss.withdrawal_reason AS withdrawal_reason,ss.superseded_by AS superseded_by,ss.inserted_at AS inserted_at,ss.occurred_at AS occurred_at,ss.idempotency_key AS idempotency_key,ss.ref AS ref,ss.content AS content,ss.source AS source,ss.status AS status,ss.sealed AS sealed,ss.created_at AS created_at,ss.updated_at AS updated_at,(SELECT group_concat(soul_id) FROM (SELECT soul_id FROM shard_souls WHERE shard_id=ss.id ORDER BY soul_id)) AS soul_ids,(SELECT group_concat(trait_id) FROM (SELECT trait_id FROM shard_citations WHERE shard_id=ss.id ORDER BY trait_id)) AS trait_ids,(SELECT json_group_array(tag) FROM (SELECT tag FROM shard_tags WHERE shard_id=ss.id ORDER BY tag)) AS tags"

let c_id = Db.col 0 "id"
let c_withdrawn_at = Db.col 1 "withdrawn_at"
let c_withdrawal_reason = Db.col 2 "withdrawal_reason"
let c_superseded_by = Db.col 3 "superseded_by"
let c_inserted_at = Db.col 4 "inserted_at"
let c_occurred_at = Db.col 5 "occurred_at"
let c_idempotency_key = Db.col 6 "idempotency_key"
let c_ref = Db.col 7 "ref"
let c_content = Db.col 8 "content"
let c_source = Db.col 9 "source"
let c_status = Db.col 10 "status"
let c_sealed = Db.col 11 "sealed"
let c_created_at = Db.col 12 "created_at"
let c_updated_at = Db.col 13 "updated_at"
let c_soul_ids = Db.col 14 "soul_ids"
let c_trait_ids = Db.col 15 "trait_ids"
let c_tags = Db.col 16 "tags"

let ids row column =
  match Db.text_opt row column with
  | None -> []
  | Some text ->
      (* In JavaScript, int_of_float would keep 32 bits. *)
      List.map (fun id -> Json.to_int (Json.number (Num.of_text id))) (Text.split_on "," text)

let tags row =
  match Db.text row c_tags with
  | "[]" -> []
  | text -> List.map (fun tag -> Text.stored (Json.to_text tag)) (Json.items (Json.parse text))

let of_row row =
  {
    id = Db.int row c_id;
    withdrawn_at = Db.real_opt row c_withdrawn_at;
    withdrawal_reason = Db.text_opt row c_withdrawal_reason;
    superseded_by = Db.int_opt row c_superseded_by;
    inserted_at = Db.real_opt row c_inserted_at;
    occurred_at = Db.real_opt row c_occurred_at;
    idempotency_key = Db.text_opt row c_idempotency_key;
    ref_ = Db.text_opt row c_ref;
    content = Db.text row c_content;
    source = Db.text row c_source;
    is_faded = Db.text row c_status = "faded";
    is_sealed = Db.int row c_sealed = 1;
    soul_ids = ids row c_soul_ids;
    trait_ids = ids row c_trait_ids;
    tags = tags row;
    created_at = Db.real row c_created_at;
    updated_at = Db.real row c_updated_at;
  }

let find db id =
  Db.one db ("SELECT " ^ columns ^ " FROM soul_shards ss WHERE ss.id = ?") [ Db.of_int id ] of_row

let missing id = Fault.raise_ Not_found ("Shard not found: " ^ Num.show id)
let get db id = match find db id with Some shard -> shard | None -> missing id

(** Complains about shards that no longer count, or never did. *)
let demand_citable db id =
  match
    Db.one db "SELECT withdrawn_at FROM soul_shards WHERE id = ?" [ Db.of_int id ] (fun row ->
        Db.real_opt row (Db.col 0 "withdrawn_at") <> None)
  with
  | None -> missing id
  | Some false -> ()
  | Some true -> Fault.raise_ Validation "Cannot cite a retracted or superseded shard."

(* {1 Lists and searches} *)

type filter = Pending | Sealed | Faded | All

type options = {
  status : filter option;
  soul_id : int option;
  source : string option;
  tags : string list;
  expiry_days : float option;
  limit : float;
  offset : float;
}

let any =
  {
    status = None;
    soul_id = None;
    source = None;
    tags = [];
    expiry_days = None;
    limit = 100.;
    offset = 0.;
  }

type page = { items : t list; total : int; has_more : bool }

(** The conditions of a query with their parameters. Lists show pending shards by default,
    searches all. *)
let matching ?query options ~now =
  let status = Option.value options.status ~default:(if query = None then Pending else All) in
  let conditions =
    (match query with
    | Some query ->
        [ ("ss.id IN (SELECT rowid FROM shard_fts WHERE shard_fts MATCH ?)", [ Db.of_text query ]) ]
    | None -> [])
    @ (if status = All then [] else [ ("ss.withdrawn_at IS NULL", []) ])
    @ (match status with
      | All -> []
      | Sealed -> [ ("ss.sealed = 1", []) ]
      | Faded -> [ ("ss.status = ?", [ Db.of_text "faded" ]) ]
      | Pending -> [ ("ss.status = ?", [ Db.of_text "pending" ]); ("ss.sealed = 0", []) ])
    @ (match options.soul_id with
      | Some id ->
          [
            ( "EXISTS (SELECT 1 FROM shard_souls sr WHERE sr.shard_id = ss.id AND sr.soul_id = ?)",
              [ Db.of_int id ] );
          ]
      | None -> [])
    @ (match options.source with
      | Some source -> [ ("ss.source = ?", [ Db.of_text source ]) ]
      | None -> [])
    @ List.map
        (fun tag ->
          ( "EXISTS (SELECT 1 FROM shard_tags st WHERE st.shard_id = ss.id AND st.tag = ?)",
            [ Db.of_text tag ] ))
        options.tags
    @
    match options.expiry_days with
    | Some days ->
        [ ("ss.created_at > ?", [ Db.of_real (now -. Num.unfused (days *. Calendar.day_ms)) ]) ]
    | None -> []
  in
  ( (match conditions with
    | [] -> "1 = 1"
    | _ -> Text.concat " AND " (List.map fst conditions)),
    Slice.concat_map snd conditions )

let is_empty_query = function Some query -> Text.is_blank query | None -> false

let c_count = Db.col 0 "count"

(** Whether it is quicker to sort all shards of a soul than to walk through those of all souls until
    enough are found. Reading one with its links costs about four times as much as passing one. *)
let is_rare db soul_id ~wanted =
  let most = 1000 in
  Db.one db
    ("SELECT (SELECT COUNT(*) FROM (SELECT 1 FROM shard_souls WHERE soul_id = ? LIMIT "
    ^ string_of_int (most + 1) ^ ")) AS count, COALESCE((SELECT MAX(id) FROM soul_shards), 0) AS last")
    [ Db.of_int soul_id ]
    (fun row ->
      let count = Db.int row c_count and last = Db.int row (Db.col 1 "last") in
      count <= most && 4. *. float_of_int (count * count) < wanted *. float_of_int last)
  = Some true

let of_soul = "shard_souls sr CROSS JOIN soul_shards ss ON ss.id = sr.shard_id WHERE sr.soul_id = ? AND "

(** The latest first. The limit is a part of the statement, as it helps to choose the plan. *)
let list ?query db options ~now =
  if is_empty_query query then []
  else
    let bound value = Num.max 0. (Num.trunc value) in
    let limit = Num.min 1000. (bound options.limit) and offset = bound options.offset in
    let select from (conditions, params) order =
      Db.all db
        ("SELECT " ^ columns ^ " FROM " ^ from ^ conditions ^ " ORDER BY " ^ order ^ " LIMIT "
       ^ Num.to_string limit ^ " OFFSET ?")
        (params @ [ Db.of_real offset ])
        of_row
    in
    match (query, options) with
    | None, { soul_id = Some id; status = None | Some Pending; _ }
      when is_rare db id ~wanted:(limit +. offset) ->
        let conditions, params = matching { options with soul_id = None } ~now in
        (* The index of pending shards, which serves the others, gives this order. *)
        select of_soul (conditions, Db.of_int id :: params) "ss.created_at DESC, ss.id DESC"
    | _ -> select "soul_shards ss WHERE " (matching ?query options ~now) "ss.created_at DESC"

let count_of db sql params = Option.value ~default:0 (Db.one db sql params (fun row -> Db.int row c_count))

let count ?query db options ~now =
  if is_empty_query query then 0
  else
    let count from (conditions, params) =
      count_of db ("SELECT COUNT(*) AS count FROM " ^ from ^ conditions) params
    in
    match options.soul_id with
    | Some id when query = None ->
        let conditions, params = matching { options with soul_id = None } ~now in
        count of_soul (conditions, Db.of_int id :: params)
    | _ -> count "soul_shards ss WHERE " (matching ?query options ~now)

let page ?query db options ~now =
  let items = list ?query db options ~now in
  let total = count ?query db options ~now in
  let last = options.offset +. float_of_int (List.length items) in
  { items; total; has_more = last < float_of_int total }

(* {1 Counts} *)

(* Those of one soul start there, as the shards of all others may be many more. *)

let pending_count db soul_id =
  count_of db
    "SELECT COUNT(*) AS count FROM shard_souls sr CROSS JOIN soul_shards ss ON ss.id = sr.shard_id WHERE sr.soul_id = ? AND ss.withdrawn_at IS NULL AND ss.status = 'pending' AND ss.sealed = 0"
    [ Db.of_int soul_id ]

let c_name = Db.col 0 "name"
let c_number = Db.col 1 "count"
let named_count row = (Db.text row c_name, Db.int row c_number)

let by_source ?soul_id db =
  match soul_id with
  | Some id ->
      Db.all db
        "SELECT ss.source AS name, COUNT(*) AS count FROM shard_souls sr CROSS JOIN soul_shards ss ON ss.id = sr.shard_id WHERE sr.soul_id = ? AND ss.withdrawn_at IS NULL AND ss.status = 'pending' GROUP BY ss.source ORDER BY count DESC"
        [ Db.of_int id ] named_count
  | None ->
      Db.all db
        "SELECT source AS name, COUNT(*) AS count FROM soul_shards WHERE withdrawn_at IS NULL AND status = 'pending' GROUP BY source ORDER BY count DESC"
        [] named_count

let by_tag ?soul_id db =
  match soul_id with
  | Some id ->
      Db.all db
        "SELECT st.tag AS name, COUNT(DISTINCT st.shard_id) AS count FROM shard_souls sr CROSS JOIN soul_shards ss ON ss.id = sr.shard_id CROSS JOIN shard_tags st ON st.shard_id = ss.id WHERE sr.soul_id = ? AND ss.withdrawn_at IS NULL AND ss.status = 'pending' GROUP BY st.tag ORDER BY count DESC"
        [ Db.of_int id ] named_count
  | None ->
      Db.all db
        "SELECT st.tag AS name, COUNT(DISTINCT st.shard_id) AS count FROM shard_tags st JOIN soul_shards ss ON ss.id = st.shard_id WHERE ss.withdrawn_at IS NULL AND ss.status = 'pending' GROUP BY st.tag ORDER BY count DESC"
        [] named_count

(** How many pending shards each soul has that has any. *)
let by_soul db =
  Db.all db
    "SELECT sr.soul_id AS soul_id, COUNT(*) AS count FROM soul_shards ss JOIN shard_souls sr ON sr.shard_id = ss.id WHERE ss.withdrawn_at IS NULL AND ss.status = 'pending' AND ss.sealed = 0 GROUP BY sr.soul_id"
    []
    (fun row -> (Db.int row (Db.col 0 "soul_id"), Db.int row c_number))

(* {1 Changes} *)

let normalize_tag tag = Text.trim (Text.lowercase tag)

let normalize_tags tags =
  Slice.distinct (List.filter (fun tag -> tag <> "") (List.map normalize_tag tags))

(** Counts for a trait from now on. *)
let cite db id ~trait_id ~now =
  demand_citable db id;
  Db.run db "INSERT OR IGNORE INTO shard_citations (shard_id, trait_id, created_at) VALUES (?, ?, ?)"
    [ Db.of_int id; Db.of_int trait_id; Db.of_real now ]

(** Takes a shard out of the evidence, for a reason or for a better one. *)
let withdraw ?reason ?by db id ~now =
  Db.transaction db (fun () ->
      if (get db id).withdrawn_at <> None then
        Fault.raise_ Validation "Shard is already retracted or superseded.";
      (match by with
      | Some other ->
          if other = id then Fault.raise_ Validation "A shard cannot supersede itself.";
          if (get db other).withdrawn_at <> None then
            Fault.raise_ Validation "Replacement shard is withdrawn."
      | None ->
          if Text.is_blank (Option.value reason ~default:"") then
            Fault.raise_ Validation "Retraction requires a reason.");
      Db.run db
        "UPDATE soul_shards SET withdrawn_at=?, withdrawal_reason=?, superseded_by=?, updated_at=? WHERE id=?"
        [
          Db.of_real now;
          Db.of_text_opt reason;
          Db.of_int_opt by;
          Db.of_real now;
          Db.of_int id;
        ];
      get db id)

(** Unseals shards, and gives those that exist, by id. *)
let reveal db ids ~now =
  List.iter
    (fun id ->
      Db.run db "UPDATE soul_shards SET sealed = 0, updated_at = ? WHERE id = ?"
        [ Db.of_real now; Db.of_int id ])
    ids;
  List.filter_map (find db) (List.sort_uniq compare ids)

(** Fades shards that enough traits cite already. *)
let fade_exhausted ?(threshold = 2.) db ~now =
  Db.change db
    "UPDATE soul_shards SET status = 'faded', updated_at = ? WHERE status = 'pending' AND id IN (SELECT shard_id FROM shard_citations GROUP BY shard_id HAVING COUNT(DISTINCT trait_id) >= ?)"
    [ Db.of_real now; Db.of_real threshold ]
