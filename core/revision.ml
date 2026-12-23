(** The record of how traits and essences came to be what they are. *)

type entity = Trait | Essence

type t = {
  id : int;
  entity : entity;
  entity_id : int;
  soul_id : int;
  old_text : string option;
  new_text : string;
  reason : string option;
  operator : string option;
  created_at : float;
  shard_ids : int list;
  trace_ids : int list;
}

let entity_name = function Trait -> "trait" | Essence -> "essence"

type cause = { shard_ids : int list; reason : string option; operator : string option }

let because reason = { shard_ids = []; reason = Some reason; operator = None }

let add_shards db id shard_ids =
  List.iter
    (fun shard_id ->
      Db.run db "INSERT OR IGNORE INTO soul_revision_shards (revision_id,shard_id) VALUES (?,?)"
        [ Db.of_int id; Db.of_int shard_id ])
    shard_ids

let record db entity ~entity_id ~soul_id ~before ~after cause ~now =
  let operator = match cause.operator with Some "" -> None | operator -> operator in
  let reason =
    match (operator, cause.reason) with
    | None, reason -> reason
    | Some _, (None | Some "") -> Some "operator correction"
    | Some _, Some reason -> Some ("operator correction: " ^ reason)
  in
  let id =
    Db.insert db
      "INSERT INTO soul_revisions (entity,entity_id,soul_id,old_text,new_text,reason,operator,created_at) VALUES (?,?,?,?,?,?,?,?)"
      [
        Db.of_text (entity_name entity);
        Db.of_int entity_id;
        Db.of_int soul_id;
        Db.of_text_opt before;
        Db.of_text after;
        Db.of_text_opt reason;
        Db.of_text_opt cause.operator;
        Db.of_real now;
      ]
  in
  if List.exists (fun shard_id -> Trace.behind_shard db shard_id <> []) cause.shard_ids then
    add_shards db id cause.shard_ids;
  id

(** The number that callers name to be sure that nobody else changed the soul meanwhile. *)
let latest db soul_id =
  Option.get
    (Db.one db "SELECT COALESCE(MAX(id),0) AS id FROM soul_revisions WHERE soul_id = ?"
       [ Db.of_int soul_id ]
       (fun row -> Db.int row (Db.col 0 "id")))

let of_row row =
  {
    id = Db.int row (Db.col 0 "id");
    entity = (if Db.text row (Db.col 1 "entity") = "trait" then Trait else Essence);
    entity_id = Db.int row (Db.col 2 "entity_id");
    soul_id = Db.int row (Db.col 3 "soul_id");
    old_text = Db.text_opt row (Db.col 4 "old_text");
    new_text = Db.text row (Db.col 5 "new_text");
    reason = Db.text_opt row (Db.col 6 "reason");
    operator = Db.text_opt row (Db.col 7 "operator");
    created_at = Db.real row (Db.col 8 "created_at");
    shard_ids = [];
    trace_ids = [];
  }

(** The latest first. *)
let history ?soul_id ?trait_id ?(limit = 100.) db =
  let conditions =
    Option.to_list (Option.map (fun id -> ("soul_id = ?", Db.of_int id)) soul_id)
    @ Option.to_list (Option.map (fun id -> ("entity = 'trait' AND entity_id = ?", Db.of_int id)) trait_id)
  in
  let ids sql (revision : t) =
    Db.all db sql [ Db.of_int revision.id ] (fun row -> Db.int row (Db.col 0 "id"))
  in
  let revisions =
    Db.all db
      ("SELECT id,entity,entity_id,soul_id,old_text,new_text,reason,operator,created_at FROM soul_revisions"
      ^ (match conditions with
        | [] -> ""
        | _ -> " WHERE " ^ Text.concat " AND " (List.map fst conditions))
      ^ " ORDER BY id DESC LIMIT ?")
      (List.map snd conditions @ [ Db.of_real (Num.min 1000. (Num.max 0. limit)) ])
      of_row
  in
  let has_traces = Schema.has_traces db in
  List.map
    (fun revision ->
      match
        ids "SELECT shard_id AS id FROM soul_revision_shards WHERE revision_id=? ORDER BY shard_id"
          revision
      with
      | [] -> revision
      | shard_ids ->
          {
            revision with
            shard_ids;
            trace_ids =
              (if has_traces then
                 ids
                   "SELECT DISTINCT st.trace_id AS id FROM shard_traces st JOIN soul_revision_shards rs ON rs.shard_id=st.shard_id WHERE rs.revision_id=? ORDER BY st.trace_id"
                   revision
               else []);
          })
    revisions
