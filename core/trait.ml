(** Traits: principles that a soul has earned, each with where it came from. *)

type status = Active | Consolidated | Promoted | Reverted

let statuses = [ Active; Consolidated; Promoted; Reverted ]

let status_name = function
  | Active -> "active"
  | Consolidated -> "consolidated"
  | Promoted -> "promoted"
  | Reverted -> "reverted"

let status name =
  match List.find_opt (fun status -> status_name status = name) statuses with
  | Some status -> status
  | None -> Fault.raise_ Validation ("Unsupported trait status: " ^ name ^ ".")

type t = {
  id : int;
  soul_id : int;
  principle : string;
  provenance : string;
  generation : int;  (** the level of the soul it belongs to *)
  status : status;
  merged_into : int option;
  created_at : float;
  updated_at : float;
}

(* {1 Rows} *)

let columns =
  "id,soul_id,principle,provenance,generation,status,merged_into,created_at,updated_at"

let c_id = Db.col 0 "id"
let c_soul_id = Db.col 1 "soul_id"
let c_principle = Db.col 2 "principle"
let c_provenance = Db.col 3 "provenance"
let c_generation = Db.col 4 "generation"
let c_status = Db.col 5 "status"
let c_merged_into = Db.col 6 "merged_into"
let c_created_at = Db.col 7 "created_at"
let c_updated_at = Db.col 8 "updated_at"

let of_row row =
  {
    id = Db.int row c_id;
    soul_id = Db.int row c_soul_id;
    principle = Db.text row c_principle;
    provenance = Db.text row c_provenance;
    generation = Db.int row c_generation;
    status = status (Db.text row c_status);
    merged_into = Db.int_opt row c_merged_into;
    created_at = Db.real row c_created_at;
    updated_at = Db.real row c_updated_at;
  }

(* {1 Reading} *)

let find db id =
  Db.one db ("SELECT " ^ columns ^ " FROM soul_traits WHERE id = ?") [ Db.of_int id ] of_row

let get db id =
  match find db id with
  | Some trait -> trait
  | None -> Fault.raise_ Not_found ("Trait not found: " ^ Num.show id)

(** Ordered by age; of the same age, as the index on souls and states has them. *)
let list ?status ?generation db soul_id =
  let condition column = function Some _ -> " AND " ^ column ^ " = ?" | None -> "" in
  Db.all db
    ("SELECT " ^ columns ^ " FROM soul_traits WHERE soul_id = ?" ^ condition "status" status
    ^ condition "generation" generation ^ " ORDER BY created_at ASC")
    ((Db.of_int soul_id :: Option.to_list (Option.map (fun s -> Db.of_text (status_name s)) status))
    @ Option.to_list (Option.map Db.of_int generation))
    of_row

let c_count = Db.col 0 "count"

let count_active db soul_id =
  Option.value ~default:0
    (Db.one db
       "SELECT COUNT(*) AS count FROM soul_traits WHERE soul_id = ? AND status = 'active'"
       [ Db.of_int soul_id ]
       (fun row -> Db.int row c_count))

(** How many active traits a soul may have, unless a call says otherwise. *)
let default_limit = 10.

(* {1 Changes} *)

let check_principle text =
  if Text.is_blank text then Fault.raise_ Validation "Trait principle must not be empty."

let check_provenance text =
  if Text.is_blank text then
    Fault.raise_ Validation "Trait provenance must not be empty. No provenance, no trait."

let insert db ~soul_id ~principle ~provenance ~generation ~now =
  Db.insert db
    "INSERT INTO soul_traits (soul_id, principle, provenance, generation, status, created_at, updated_at) VALUES (?, ?, ?, ?, 'active', ?, ?)"
    [
      Db.of_int soul_id;
      Db.of_text principle;
      Db.of_text provenance;
      Db.of_int generation;
      Db.of_real now;
      Db.of_real now;
    ]

let set_status db id status ~now =
  Db.run db "UPDATE soul_traits SET status = ?, updated_at = ? WHERE id = ?"
    [ Db.of_text (status_name status); Db.of_real now; Db.of_int id ]

let revert db id ~now =
  let trait = get db id in
  if trait.status <> Active then
    Fault.raise_ State
      ("Trait " ^ Num.show id ^ " is not active (status: " ^ status_name trait.status ^ ").");
  set_status db id Reverted ~now;
  get db id

(** Answers warnings as well. *)
let reactivate ?strict ?(limit = default_limit) db id ~now =
  let trait = get db id in
  if trait.status = Active then
    Fault.raise_ State ("Trait " ^ Num.show id ^ " is already active.");
  let warnings =
    if float_of_int (count_active db trait.soul_id) >= limit then
      [ "Soul is at the trait limit. Level up before reactivating traits." ]
    else []
  in
  (match warnings with
  | warning :: _ when Config.resolve_strict db strict -> Fault.raise_ State warning
  | _ -> ());
  set_status db id Active ~now;
  (get db id, warnings)
