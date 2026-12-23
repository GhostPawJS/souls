(** Souls: who somebody is, in a few words, at a level. *)

type t = {
  id : int;
  external_id : string option;
  name : string;
  slug : string option;
  essence : string;
  description : string;
  level : int;
  created_at : float;
  updated_at : float;
  deleted_at : float option;  (** since when it is dormant *)
  last_attuned_at : float option;
}

let is_dormant soul = soul.deleted_at <> None

(* {1 Rows} *)

let columns =
  "id,external_id,name,slug,essence,description,level,created_at,updated_at,deleted_at,last_attuned_at"

let c_id = Db.col 0 "id"
let c_external_id = Db.col 1 "external_id"
let c_name = Db.col 2 "name"
let c_slug = Db.col 3 "slug"
let c_essence = Db.col 4 "essence"
let c_description = Db.col 5 "description"
let c_level = Db.col 6 "level"
let c_created_at = Db.col 7 "created_at"
let c_updated_at = Db.col 8 "updated_at"
let c_deleted_at = Db.col 9 "deleted_at"
let c_last_attuned_at = Db.col 10 "last_attuned_at"

let of_row row =
  {
    id = Db.int row c_id;
    external_id = Db.text_opt row c_external_id;
    name = Db.text row c_name;
    slug = Db.text_opt row c_slug;
    essence = Db.text row c_essence;
    description = Db.text row c_description;
    level = Db.int row c_level;
    created_at = Db.real row c_created_at;
    updated_at = Db.real row c_updated_at;
    deleted_at = Db.real_opt row c_deleted_at;
    last_attuned_at = Db.real_opt row c_last_attuned_at;
  }

(* {1 Reading} *)

let select condition = "SELECT " ^ columns ^ " FROM souls WHERE " ^ condition
let find db id = Db.one db (select "id = ?") [ Db.of_int id ] of_row

let get db id =
  match find db id with
  | Some soul -> soul
  | None -> Fault.raise_ Not_found ("Soul not found: " ^ Num.show id)

let exists db id =
  Db.one db "SELECT id FROM souls WHERE id = ?" [ Db.of_int id ] (fun row -> Db.int row c_id) <> None

(** Like {!get}, for the complaint alone. *)
let demand db id = if not (exists db id) then ignore (get db id)

let by_external_id db reference =
  Db.one db (select "external_id=?") [ Db.of_text reference ] of_row

let by_name db name = Db.one db (select "name = ? AND deleted_at IS NULL") [ Db.of_text name ] of_row
let list db = Db.all db (select "deleted_at IS NULL ORDER BY name ASC") [] of_row
let list_dormant db = Db.all db (select "deleted_at IS NOT NULL ORDER BY name ASC") [] of_row

(** The references of all active souls that have one. *)
let external_ids db =
  Db.all db "SELECT external_id FROM souls WHERE external_id IS NOT NULL AND deleted_at IS NULL" []
    (fun row -> Db.text row (Db.col 0 "external_id"))

(* 8-4-4-4-12 hexadecimal digits *)
let is_uuid text =
  let is_hex code =
    (code >= 48 && code <= 57) || (code >= 65 && code <= 70) || (code >= 97 && code <= 102)
  in
  let rec check at =
    at = 36
    || (if at = 8 || at = 13 || at = 18 || at = 23 then Text.code text at = 45
        else is_hex (Text.code text at))
       && check (at + 1)
  in
  Text.length text = 36 && check 0

(** Finds a soul by id, [ext:] reference, slug or name. *)
let resolve db reference =
  let is_uuid = is_uuid reference in
  let hint = if is_uuid then "; did you mean ext:" ^ reference ^ "?" else "" in
  let is_number = Text.is_digits reference and is_external = Text.starts_with reference "ext:" in
  let id_of = Option.map (fun soul -> soul.id) in
  let tried kinds =
    Text.concat ", "
      ((if is_number then [ "numeric id" ] else [])
      @ (if is_external then [ "external ref" ] else [])
      @ kinds)
  in
  (* In JavaScript, int_of_float would keep 32 bits, and find somebody else. *)
  let by_number () =
    if is_number then id_of (find db (Json.to_int (Json.number (Num.of_text reference)))) else None
  in
  let by_prefix () =
    if is_external then
      id_of (by_external_id db (Text.sub reference 4 (Text.length reference - 4)))
    else None
  in
  let by_slug () =
    match
      Db.all db "SELECT id FROM souls WHERE slug = ? AND deleted_at IS NULL"
        [ Db.of_text reference ] (fun row -> Db.int row c_id)
    with
    | [] -> None
    | [ id ] -> Some id
    | ids ->
        Fault.raise_ Validation
          ("Ambiguous soul: " ^ reference ^ "; tried " ^ tried [ "slug" ] ^ "; matching IDs: "
          ^ Text.concat ", " (List.map Num.show ids)
          ^ hint)
  in
  let by_name () = id_of (by_name db reference) in
  let by_uuid () = if is_uuid then id_of (by_external_id db reference) else None in
  match
    List.find_map (fun search -> search ()) [ by_number; by_prefix; by_slug; by_name; by_uuid ]
  with
  | Some id -> id
  | None ->
      Fault.raise_ Not_found
        ("Soul not found: " ^ reference ^ "; tried "
        ^ tried [ "slug"; "name" ]
        ^ " (resolution order: numeric id, ext: external ref, slug, name)." ^ hint)

(* {1 Checks} *)

let demand_text text message = if Text.is_blank text then Fault.raise_ Validation message
let check_name name = demand_text name "Soul name must not be empty."

let check_essence essence =
  match Text.trim essence with
  | "" | "null" | "undefined" ->
      Fault.raise_ Validation "Soul essence must not be empty or the literal null or undefined."
  | _ -> ()

let check_description text = demand_text text "Soul description must not be empty."
let check_slug slug = demand_text slug "Soul slug must not be empty when provided."

(** Whether another soul goes by one of these already. *)
let check_free ?name ?slug ?external_id ?(except = -1) db =
  let taken condition value =
    Db.one db
      (select (condition ^ " = ? AND id != ?"))
      [ Db.of_text value; Db.of_int except ]
      of_row
  in
  Option.iter
    (fun value ->
      match taken "external_id" value with
      | None -> ()
      | Some soul ->
          Fault.raise_ Conflict
            ("External id \"" ^ value ^ "\" is already bound to soul " ^ Num.show soul.id ^ " ("
           ^ soul.name ^ ")."))
    external_id;
  let check column value =
    match taken ("deleted_at IS NULL AND " ^ column) value with
    | None -> ()
    | Some soul ->
        Fault.raise_ State
          ("A soul with " ^ column ^ " \"" ^ value ^ "\" already exists (ID " ^ Num.show soul.id
         ^ "); choose a different " ^ column ^ ".")
  in
  Option.iter (check "name") name;
  Option.iter (check "slug") slug

(* {1 Changes} *)

type input = {
  name : string;
  essence : string;
  description : string;
  slug : string option;
  external_id : string option;
}

let create db (input : input) ~now =
  check_name input.name;
  check_essence input.essence;
  check_description input.description;
  Option.iter check_slug input.slug;
  check_free db ~name:input.name ?slug:input.slug ?external_id:input.external_id;
  get db
    (Db.insert db
       "INSERT INTO souls (name, slug, essence, description, level, created_at, updated_at, external_id) VALUES (?, ?, ?, ?, 1, ?, ?, ?)"
       [
         Db.of_text input.name;
         Db.of_text_opt input.slug;
         Db.of_text input.essence;
         Db.of_text input.description;
         Db.of_real now;
         Db.of_real now;
         Db.of_text_opt input.external_id;
       ])

let retire db id ~now =
  if is_dormant (get db id) then
    Fault.raise_ State ("Soul " ^ Num.show id ^ " is already dormant.");
  Db.run db "UPDATE souls SET deleted_at = ?, updated_at = ? WHERE id = ?"
    [ Db.of_real now; Db.of_real now; Db.of_int id ];
  get db id

let awaken db id ?name ~now () =
  let soul = get db id in
  if not (is_dormant soul) then Fault.raise_ State ("Soul " ^ Num.show id ^ " is not dormant.");
  Option.iter check_name name;
  check_free db ~name:(Option.value name ~default:soul.name) ?slug:soul.slug ~except:id;
  Db.run db
    "UPDATE souls SET deleted_at = NULL, name = COALESCE(?, name), updated_at = ? WHERE id = ?"
    [ Db.of_text_opt name; Db.of_real now; Db.of_int id ];
  get db id

(** Notes that somebody looked after the soul. *)
let stamp_attuned db id ~now =
  demand db id;
  Db.run db "UPDATE souls SET last_attuned_at = ?, updated_at = ? WHERE id = ?"
    [ Db.of_real now; Db.of_real now; Db.of_int id ];
  get db id
