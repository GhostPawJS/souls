(** Lists, searches and statistics of traces. *)

type options = {
  context : Moment.context;
  soul_id : int option;
  role : Trace.role option;
  state : Trace.state option;
  tag : string option;  (** with a star at the end, a prefix *)
  tag_prefix : string option;
  tags : string list;
  exclude_tags : string list;
  due_before : Moment.t option;
  text : string option;  (** has to occur in the text *)
  include_superseded : bool;
  include_retired : bool;
  limit : float option;
  offset : float;
  all : bool;
}

let any =
  {
    context = { now = None; tz = None };
    soul_id = None;
    role = None;
    state = None;
    tag = None;
    tag_prefix = None;
    tags = [];
    exclude_tags = [];
    due_before = None;
    text = None;
    include_superseded = false;
    include_retired = false;
    limit = None;
    offset = 0.;
    all = false;
  }

type page = { traces : Trace.t list; total : int; next : int option }

let empty = { traces = []; total = 0; next = None }

(** Everything, for SQLite. *)
let no_limit = 2147483647.

let check_bounds limit offset =
  let is_count value = Num.is_safe value && value >= 0. in
  if not (is_count limit && is_count offset) then
    Fault.raise_ Validation "limit and offset must be non-negative integers"

let bounds ?(default = 100.) options =
  let limit = if options.all then no_limit else Option.value options.limit ~default in
  check_bounds limit options.offset;
  (limit, options.offset)

let next_offset ~offset ~shown ~total =
  if offset < float_of_int total && int_of_float offset + shown < total then
    Some (int_of_float offset + shown)
  else None

(* {1 Filters} *)

(* The limits look needless, but keep SQLite 3.51 from turning these into joins: after a row that an
   OFFSET skips, such a join goes on with the second match of the same trace. *)
let conditions ?due_by options ~has_merges =
  let trace_tag comparison =
    " (SELECT 1 FROM soul_trace_tags g WHERE g.trace_id=t.id AND " ^ comparison ^ " LIMIT 1)"
  in
  let when_ condition sql = if condition then [ (sql, []) ] else [] in
  let given value condition = match value with Some value -> [ condition value ] | None -> [] in
  let linked =
    if options.soul_id = None && options.role = None then []
    else
      let clauses =
        when_
          (not options.include_retired)
          "EXISTS (SELECT 1 FROM souls s WHERE s.id=l.soul_id AND s.deleted_at IS NULL)"
        @ given options.soul_id (fun id -> ("l.soul_id=?", [ Db.of_int id ]))
        @ given options.role (fun role -> ("l.role=?", [ Db.of_int (Trace.role_code role) ]))
      in
      [
        ( "EXISTS (SELECT 1 FROM soul_trace_souls l WHERE "
          ^ Text.concat " AND " ("l.trace_id=t.id" :: List.map fst clauses)
          ^ " LIMIT 1)",
          Slice.concat_map snd clauses );
      ]
  in
  let is_starred = Option.fold options.tag ~none:false ~some:(fun tag -> Text.ends_with tag "*") in
  let prefix =
    match (options.tag_prefix, options.tag) with
    | (Some _ as prefix), _ -> prefix
    | None, Some tag when is_starred -> Some (Text.sub tag 0 (Text.length tag - 1))
    | _ -> None
  in
  let has_tag tag = ("EXISTS" ^ trace_tag "g.tag=?", [ Db.of_text (Shard.normalize_tag tag) ]) in
  let due_by =
    match (due_by, options.due_before) with
    | None, Some time -> Some (Moment.resolve time ~field:"dueBefore" options.context)
    | _ -> due_by
  in
  when_ (not options.include_superseded) (Trace.is_head ~has_merges)
  @ when_
      (not options.include_retired)
      "EXISTS (SELECT 1 FROM soul_trace_souls l JOIN souls s ON s.id=l.soul_id WHERE l.trace_id=t.id AND s.deleted_at IS NULL LIMIT 1)"
  @ linked
  @ given options.state (fun state -> ("t.state=?", [ Db.of_int (Trace.state_code state) ]))
  @ List.map
      (fun tag -> ("NOT EXISTS" ^ trace_tag "g.tag=?", [ Db.of_text (Shard.normalize_tag tag) ]))
      options.exclude_tags
  @ given prefix (fun prefix ->
        let prefix = Db.of_text (Shard.normalize_tag prefix) in
        ("EXISTS" ^ trace_tag "substr(g.tag,1,length(?))=?", [ prefix; prefix ]))
  @ given (if is_starred then None else options.tag) has_tag
  @ given due_by (fun due -> ("t.due_at<=?", [ Db.of_real due ]))
  @ given options.text (fun text -> ("instr(lower(t.text),lower(?))>0", [ Db.of_text text ]))
  @ List.map has_tag options.tags

let where = function
  | [] -> ""
  | conditions -> " WHERE " ^ Text.concat " AND " (List.map fst conditions)

let params conditions = Slice.concat_map snd conditions
let from conditions = " FROM soul_traces t" ^ where conditions

(* {1 Lists} *)

let newest_first = " ORDER BY t.updated_at DESC,t.id DESC"

(** All matching traces without what other tables know about them, see {!Trace.complete}. *)
let bare ?due_by ?(order = newest_first) db options =
  let conditions = conditions ?due_by options ~has_merges:(Trace.has_merges db) in
  Db.all db ("SELECT " ^ Trace.columns ^ from conditions ^ order) (params conditions) Trace.of_row

let list db options =
  let limit, offset = bounds options in
  if not (Schema.has_traces db) then empty
  else
    let conditions = conditions options ~has_merges:(Trace.has_merges db) in
    let traces =
      Db.all db
        ("SELECT " ^ Trace.columns ^ from conditions ^ newest_first ^ " LIMIT ? OFFSET ?")
        (params conditions @ [ Db.of_real limit; Db.of_real offset ])
        Trace.of_row
    in
    let shown = List.length traces in
    let total =
      if offset = 0. && float_of_int shown < limit then shown
      else Shard.count_of db ("SELECT count(*) AS count" ^ from conditions) (params conditions)
    in
    { traces = Trace.complete_all db traces; total; next = next_offset ~offset ~shown ~total }

(* {1 Due} *)

let default_within = 3. *. Calendar.day_ms

(** Open traces that are due by then, or were already. *)
let due db ?(within = default_within) options =
  let now = Moment.now options.context in
  let limit = Option.value options.limit ~default:100. in
  check_bounds limit options.offset;
  if not (Num.is_finite within && within >= 0.) then
    Fault.raise_ Validation "within must be non-negative";
  let due_by = Num.trunc (now +. within) in
  if not (Calendar.is_time due_by) then Fault.range "Invalid time value";
  if not (Schema.has_traces db) then empty
  else (
    if (Calendar.of_time due_by).year > 9999 then Moment.fail "dueBefore";
    Moment.check_zone options.context ~field:"dueBefore";
    let found = bare db { options with state = Some Open } ~due_by ~order:" ORDER BY t.due_at,t.id" in
    let limit = if options.all then no_limit else limit in
    let traces = Slice.window ~offset:options.offset ~limit found |> Trace.complete_all db in
    let total = List.length found in
    {
      traces;
      total;
      next = next_offset ~offset:options.offset ~shown:(List.length traces) ~total;
    })

(* {1 Searches} *)

type found = { page : page; ranks : float option list; by_words : bool }

(** The words of a query as FTS5 wants them; a star at the end asks for a prefix. *)
let terms query =
  let term word =
    let size = Text.length word in
    let is_prefix = size > 1 && Text.ends_with word "*" in
    let word = if is_prefix then Text.sub word 0 (size - 1) else word in
    "\"" ^ Text.replace_all word "\"" "\"\"" ^ "\"" ^ if is_prefix then "*" else ""
  in
  Text.concat " AND " (List.map term (Text.words query))

let pattern query =
  let escape text special = Text.replace_all text special ("\\" ^ special) in
  "%" ^ List.fold_left escape query [ "\\"; "%"; "_" ] ^ "%"

let c_rank = Db.col 11 "rank"

let search db query options =
  let limit, offset = bounds options ~default:20. in
  if not (Schema.has_traces db) then { page = empty; ranks = []; by_words = false }
  else
    let filters = conditions options ~has_merges:(Trace.has_merges db) in
    let run ~by_words =
      let conditions =
        filters
        @
        if by_words then [ ("soul_traces_fts MATCH ?", [ Db.of_text (terms query) ]) ]
        else
          let pattern = Db.of_text (pattern query) in
          [
            ( "(t.text LIKE ? ESCAPE '\\' OR t.settle_reason LIKE ? ESCAPE '\\')",
              [ pattern; pattern ] );
          ]
      in
      let from =
        " FROM soul_traces t "
        ^ (if by_words then "JOIN soul_traces_fts ON soul_traces_fts.rowid=t.id" else "")
        ^ where conditions
      in
      let found =
        Db.all db
          ("SELECT " ^ Trace.columns
          ^ (if by_words then ",bm25(soul_traces_fts) AS rank" else ",NULL AS rank")
          ^ from ^ " ORDER BY "
          ^ (if by_words then "rank ASC," else "")
          ^ "t.updated_at DESC,t.id LIMIT ? OFFSET ?")
          (params conditions @ [ Db.of_real limit; Db.of_real offset ])
          (fun row -> (Trace.of_row row, Db.real_opt row c_rank))
      in
      let shown = List.length found in
      let total =
        if offset = 0. && float_of_int shown < limit then shown
        else Shard.count_of db ("SELECT count(*) AS count" ^ from) (params conditions)
      in
      {
        page =
          {
            traces = Trace.complete_all db (List.map fst found);
            total;
            next = next_offset ~offset ~shown ~total;
          };
        ranks = List.map snd found;
        by_words;
      }
    in
    (* Without an index, or without words in the query, look for the text itself. *)
    if Text.words query <> [] && Schema.has db "soul_traces_fts" then
      match run ~by_words:true with
      | found -> found
      | exception error when Fault.is_own error -> run ~by_words:false
    else run ~by_words:false

(** What a prompt says about the open traces of a soul. *)
let commitments db soul_id ~only_due ~now =
  let options =
    { any with soul_id = Some soul_id; context = { now = Option.map (fun t -> Moment.At t) now; tz = None } }
  in
  let traces =
    if only_due then (due db options).traces
    else if Schema.has_traces db then bare db { options with state = Some Open }
    else []
  in
  let line (trace : Trace.t) =
    "- trace #" ^ Num.show trace.id ^ ": " ^ trace.text
    ^ match trace.due_at with Some due -> " (due " ^ Calendar.to_iso due ^ ")" | None -> ""
  in
  match traces with
  | [] -> ""
  | _ -> "\n\n## Open commitments\n" ^ Text.concat "\n" (List.map line traces)
