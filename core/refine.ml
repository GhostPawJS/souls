(** Changes to who a soul is. They ask for evidence: strictly, or with a warning. *)

type evidence = {
  shard_ids : int list;
  operator : string option;
  reason : string option;
  strict : bool option;
  check : Readiness.options;
}

let is_said = function Some text -> not (Text.is_blank text) | None -> false
let cause evidence : Revision.cause =
  { shard_ids = evidence.shard_ids; reason = evidence.reason; operator = evidence.operator }

(** Refuses a change without evidence when strict, unless an operator answers for it. *)
let gate db soul_id evidence =
  let warnings =
    (if Readiness.is_ready db soul_id evidence.check then []
     else [ "Soul " ^ Num.show soul_id ^ " is not crystallization-ready." ])
    @ if evidence.shard_ids = [] then [ "At least one cited shard id is required." ] else []
  in
  if warnings = [] || not (Config.resolve_strict db evidence.strict) then warnings
  else
    match evidence.operator with
    | Some operator when is_said evidence.operator ->
        [
          "operator correction by " ^ Text.trim operator ^ " bypassed: "
          ^ Text.concat " " warnings;
        ]
    | _ -> Fault.raise_ State (Text.concat " " warnings)

(** When the change takes place; citations without a time of their own are stamped by the clock. *)
let time evidence = match evidence.check.now with Some now -> now | None -> Clock.now ()

let cite_all db trait_id evidence =
  List.iter
    (fun shard_id -> Shard.cite db shard_id ~trait_id ~now:(time evidence))
    evidence.shard_ids

(* {1 Traits} *)

(** Answers the trait and warnings. *)
let add_trait ?(limit = Trait.default_limit) db soul_id ~principle ~provenance evidence =
  Trait.check_principle principle;
  Trait.check_provenance provenance;
  Db.transaction db (fun () ->
      let soul = Soul.get db soul_id in
      if float_of_int (Trait.count_active db soul_id) >= limit then
        Fault.raise_ State
          ("Soul " ^ Num.show soul_id ^ " is at the trait limit (" ^ Num.to_string limit
         ^ "). Level up before adding more traits.");
      let now = time evidence in
      let warnings = gate db soul_id evidence in
      let id = Trait.insert db ~soul_id ~principle ~provenance ~generation:soul.level ~now in
      cite_all db id evidence;
      ignore
        (Revision.record db Trait ~entity_id:id ~soul_id ~before:None ~after:principle
           (cause evidence) ~now);
      (Trait.get db id, warnings))

let revise_trait ?principle ?provenance db id cause ~now =
  Db.transaction db (fun () ->
      let before = Trait.get db id in
      Option.iter Trait.check_principle principle;
      Option.iter Trait.check_provenance provenance;
      Db.run db
        "UPDATE soul_traits SET principle = COALESCE(?, principle), provenance = COALESCE(?, provenance), updated_at = ? WHERE id = ?"
        [ Db.of_text_opt principle; Db.of_text_opt provenance; Db.of_real now; Db.of_int id ];
      let after = Trait.get db id in
      if after.principle <> before.principle || after.provenance <> before.provenance then
        ignore
          (Revision.record db Trait ~entity_id:id ~soul_id:before.soul_id
             ~before:(Some before.principle) ~after:after.principle cause ~now);
      after)

type action = Add | Revise of int option  (** the trait *)

(** Adds or revises a trait for a soul nobody else has changed, and notes that it was looked
    after. *)
let with_evidence ?limit ?expected_revision ?principle ?provenance db soul_id action evidence =
  Db.transaction db (fun () ->
      let revision = Revision.latest db soul_id in
      Option.iter
        (fun expected ->
          if expected <> float_of_int revision then
            Fault.raise_ Conflict
              ("Revision conflict: expected " ^ Num.to_string expected ^ ", found "
             ^ Num.show revision ^ "."))
        expected_revision;
      let warnings = gate db soul_id evidence in
      let trait =
        match action with
        | Add ->
            let given text = Option.value text ~default:"" in
            fst
              (add_trait ?limit db soul_id ~principle:(given principle)
                 ~provenance:(given provenance) evidence)
        | Revise (Some id) when id <> 0 && (Trait.get db id).soul_id = soul_id ->
            revise_trait db id ?principle ?provenance (cause evidence) ~now:(time evidence)
        | Revise _ -> Fault.raise_ Validation "traitId must belong to soulId."
      in
      cite_all db trait.id evidence;
      ignore (Soul.stamp_attuned db soul_id ~now:(time evidence));
      (trait, warnings))

(* {1 Souls} *)

type 'a edit = Keep | Set of 'a

type changes = {
  name : string option;
  essence : string option;
  description : string option;
  slug : string option edit;
  external_id : string option edit;
}

let flag_and_value = function
  | Keep -> [ Db.of_int 0; Db.of_text_opt None ]
  | Set value -> [ Db.of_int 1; Db.of_text_opt value ]

let edited = function Keep -> None | Set value -> value

(** Answers the soul and warnings. A new essence asks for evidence, unless an operator gives a
    reason for it and nobody wants to be strict. *)
let update db id changes evidence =
  Db.transaction db (fun () ->
      let soul = Soul.get db id in
      Option.iter Soul.check_name changes.name;
      Option.iter Soul.check_essence changes.essence;
      Option.iter Soul.check_description changes.description;
      Option.iter Soul.check_slug (edited changes.slug);
      Soul.check_free db ?name:changes.name ?slug:(edited changes.slug)
        ?external_id:(edited changes.external_id) ~except:id;
      let now = time evidence in
      let warnings =
        match changes.essence with
        | Some essence when essence <> soul.essence ->
            let is_excused =
              is_said evidence.operator && is_said evidence.reason
              && not (Config.resolve_strict db evidence.strict)
            in
            let warnings = if is_excused then [] else gate db id evidence in
            List.iter (Shard.demand_citable db) evidence.shard_ids;
            let revision =
              Revision.record db Essence ~entity_id:id ~soul_id:id ~before:(Some soul.essence)
                ~after:essence (cause evidence) ~now
            in
            Revision.add_shards db revision evidence.shard_ids;
            warnings
        | _ -> []
      in
      Db.run db
        "UPDATE souls SET external_id = CASE WHEN ? = 1 THEN ? ELSE external_id END, name = COALESCE(?, name), slug = CASE WHEN ? = 1 THEN ? ELSE slug END, essence = COALESCE(?, essence), description = COALESCE(?, description), updated_at = ? WHERE id = ?"
        (flag_and_value changes.external_id
        @ [ Db.of_text_opt changes.name ]
        @ flag_and_value changes.slug
        @ [
            Db.of_text_opt changes.essence;
            Db.of_text_opt changes.description;
            Db.of_real now;
            Db.of_int id;
          ]);
      (Soul.get db id, warnings))
