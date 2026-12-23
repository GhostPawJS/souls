(** Dropping shards: how evidence enters. *)

type input = {
  content : string;
  source : string;
  soul_ids : int list;
  tags : string list;
  is_sealed : bool;
  occurred_at : Moment.t option;
  tz : string option;
  idempotency_key : string option;
  ref_ : string option;
  trace_ids : int list;
  now : float option;
}

type result = {
  shard : Shard.t;
  triggers : int list;  (** souls that are ready to be refined now *)
  is_duplicate : bool;
}

let time = function Some now -> now | None -> Clock.now ()

let occurrence input =
  match input.occurred_at with
  | None -> None
  | Some (Said _ as moment) ->
      Some (Moment.in_utc moment ~field:"occurredAt" ~now:(time input.now) ~tz:input.tz)
  | Some (At at) when Num.is_safe at -> Some at
  | Some (At _) -> Fault.raise_ Validation "Invalid occurredAt timestamp."

let by_key db key =
  Db.one db "SELECT id FROM soul_shards WHERE idempotency_key = ?" [ Db.of_text key ] (fun row ->
      Db.int row (Db.col 0 "id"))

let demand_text text message = if Text.is_blank text then Fault.raise_ Validation message

(** Stores a shard, without a look at what it means for its souls. *)
let store db input ~inserted_at =
  let occurred_at = occurrence input in
  demand_text input.content "Shard content must not be empty.";
  demand_text input.source "Shard source must not be empty.";
  if input.soul_ids = [] then
    Fault.raise_ Validation "At least one soulId is required per shard.";
  List.iter (Soul.demand db) input.soul_ids;
  let now = time input.now in
  let id =
    Db.insert db
      "INSERT INTO soul_shards (content, source, status, sealed, created_at, updated_at, occurred_at, idempotency_key, ref, inserted_at) VALUES (?, ?, 'pending', ?, ?, ?, ?, ?, ?, ?)"
      [
        Db.of_text (Text.collapse_spaces input.content);
        Db.of_text input.source;
        Db.of_int (if input.is_sealed then 1 else 0);
        Db.of_real now;
        Db.of_real now;
        Db.of_real_opt occurred_at;
        Db.of_text_opt input.idempotency_key;
        Db.of_text_opt input.ref_;
        Db.of_real (Option.value inserted_at ~default:now);
      ]
  in
  List.iter
    (fun soul_id ->
      Db.run db "INSERT INTO shard_souls (shard_id, soul_id) VALUES (?, ?)"
        [ Db.of_int id; Db.of_int soul_id ])
    input.soul_ids;
  List.iter
    (fun tag ->
      Db.run db "INSERT OR IGNORE INTO shard_tags (shard_id, tag) VALUES (?, ?)"
        [ Db.of_int id; Db.of_text tag ])
    (Shard.normalize_tags input.tags);
  List.iter
    (fun trace_id ->
      ignore (Trace_change.cite db ~shard_id:id trace_id { now = None; tz = None }))
    input.trace_ids;
  Shard.get db id

(** The shard of an earlier call with the same key, or a new one: then [true]. *)
let find_or_store ?inserted_at db input =
  List.iter
    (fun id -> if Trace.find db id = None then Trace.missing id)
    input.trace_ids;
  match Option.bind input.idempotency_key (by_key db) with
  | Some id -> (Shard.get db id, false)
  | None -> (store db input ~inserted_at, true)

let triggers db soul_ids (options : Readiness.options) ~now =
  List.filter
    (fun id -> Readiness.is_ready db id { options with now = Some now })
    soul_ids

let one ?inserted_at db input options =
  Db.transaction db (fun () ->
      let shard, is_new = find_or_store ?inserted_at db input in
      let now = Option.value inserted_at ~default:(time input.now) in
      {
        shard;
        triggers = (if is_new then triggers db input.soul_ids options ~now else []);
        is_duplicate = not is_new;
      })

let rec distinct = function
  | [] -> []
  | first :: rest -> first :: distinct (List.filter (fun other -> other <> first) rest)

(** Drops all or none, and looks at each soul once. *)
let many db inputs (options : Readiness.options) =
  Db.transaction db (fun () ->
      let results =
        List.map
          (fun input ->
            let shard, is_new = find_or_store db input in
            { shard; triggers = []; is_duplicate = not is_new })
          inputs
      in
      let soul_ids = distinct (List.concat_map (fun input -> input.soul_ids) inputs) in
      (results, triggers db soul_ids options ~now:(time options.now)))
