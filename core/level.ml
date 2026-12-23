(** Levels: every so often, traits are merged, absorbed by the essence, or carried on. *)

type t = {
  id : int;
  soul_id : int;
  level : int;
  essence_before : string;
  essence_after : string;
  consolidated : int list;
  promoted : int list;
  carried : int list;
  merged : int list;
  created_at : float;
}

type group = { sources : int list; principle : string; provenance : string }

type plan = {
  essence : string;
  consolidations : group list;
  promoted : int list;
  carried : int list;
}

let ids row column = List.map Json.to_int (Json.items (Json.parse (Db.text row column)))

let of_row row =
  {
    id = Db.int row (Db.col 0 "id");
    soul_id = Db.int row (Db.col 1 "soul_id");
    level = Db.int row (Db.col 2 "level");
    essence_before = Db.text row (Db.col 3 "essence_before");
    essence_after = Db.text row (Db.col 4 "essence_after");
    consolidated = ids row (Db.col 5 "traits_consolidated");
    promoted = ids row (Db.col 6 "traits_promoted");
    carried = ids row (Db.col 7 "traits_carried");
    merged = ids row (Db.col 8 "traits_merged");
    created_at = Db.real row (Db.col 9 "created_at");
  }

let columns =
  "SELECT id,soul_id,level,essence_before,essence_after,traits_consolidated,traits_promoted,traits_carried,traits_merged,created_at FROM soul_levels WHERE soul_id = ?"

let history db soul_id = Db.all db (columns ^ " ORDER BY level ASC") [ Db.of_int soul_id ] of_row

(* {1 Validation} *)

type verdict = {
  missing : int list;  (** active traits that the plan forgets *)
  duplicate : int list;
  invalid : int list;  (** traits that are not active *)
  is_valid : bool;
  errors : string list;
  warnings : string list;
  backed : (int * int) list option;  (** carried traits, and how many of their shards are backed by traces *)
}

let backed_shards db ~has_merges trait_id =
  Shard.count_of db
    ("SELECT count(DISTINCT c.shard_id) AS count FROM shard_citations c JOIN shard_traces st ON st.shard_id=c.shard_id JOIN soul_traces t ON t.id=st.trace_id WHERE c.shard_id IN (SELECT id FROM soul_shards WHERE withdrawn_at IS NULL) AND c.trait_id=? AND t.state IN (0,1) AND "
    ^ Trace.is_head ~has_merges)
    [ Db.of_int trait_id ]

let validate ?strict ?(limit = Trait.default_limit) db soul_id plan =
  if Text.is_blank plan.essence then
    Fault.raise_ Validation "Level-up plan must include a non-empty newEssence.";
  let active =
    Db.all db "SELECT id, principle FROM soul_traits WHERE soul_id = ? AND status = 'active'"
      [ Db.of_int soul_id ]
      (fun row -> (Db.int row (Db.col 0 "id"), Db.text row (Db.col 1 "principle")))
  in
  let is_active id = List.mem_assoc id active in
  let planned =
    List.concat_map (fun group -> group.sources) plan.consolidations @ plan.promoted @ plan.carried
  in
  let _, duplicate =
    List.fold_left
      (fun (seen, repeated) id ->
        if List.mem id seen then (seen, id :: repeated) else (id :: seen, repeated))
      ([], []) planned
  in
  let duplicate = List.rev duplicate in
  let invalid = List.filter (fun id -> not (is_active id)) planned in
  let missing = List.filter (fun id -> not (List.mem id planned)) (List.map fst active) in
  let count = List.length active in
  let resulting = List.length plan.carried + List.length plan.consolidations in
  let limit_errors =
    (if float_of_int resulting > limit && resulting >= count then
       [
         "Resulting active trait count " ^ string_of_int resulting ^ " exceeds trait limit "
         ^ Num.to_string limit ^ ".";
       ]
     else [])
    @
    if float_of_int count >= limit && resulting > count then
      [ "Cannot increase active traits while at or above the trait limit." ]
    else []
  in
  let group_errors group =
    (if group.sources = [] then [ "Consolidation groups must not be empty." ] else [])
    @
    if Text.is_blank group.principle || Text.is_blank group.provenance then
      [ "Merged principle and provenance must be non-empty." ]
    else []
  in
  let is_weak group =
    let members =
      List.filter_map
        (fun (id, principle) ->
          if List.mem id group.sources then Some (Grams.of_text principle) else None)
        active
    in
    List.compare_length_with members 2 < 0
    || List.exists (fun (a, b) -> Similar.grams a b < 0.15) (Evidence.pairs members)
  in
  let level =
    Option.value ~default:1
      (Db.one db "SELECT level FROM souls WHERE id = ?" [ Db.of_int soul_id ] (fun row ->
           Db.int row (Db.col 0 "level")))
  in
  let is_premature id =
    match Trait.find db id with Some trait -> level - trait.generation < 2 | None -> false
  in
  let warnings =
    List.filter_map
      (fun group ->
        if is_weak group then
          Some "Weak consolidation: source traits have little wording overlap."
        else None)
      plan.consolidations
    @ List.filter_map
        (fun id ->
          if is_premature id then
            Some
              ("Premature promotion: trait " ^ Num.show id
             ^ " has survived fewer than two level-ups.")
          else None)
        plan.promoted
  in
  let errors = limit_errors @ List.concat_map group_errors plan.consolidations in
  let verdict =
    {
      missing;
      duplicate;
      invalid;
      is_valid = false;
      errors;
      warnings = warnings @ errors;
      backed = None;
    }
  in
  if duplicate <> [] || invalid <> [] || missing <> [] then verdict
  else if errors <> [] && Config.resolve_strict db strict then { verdict with warnings }
  else
    {
      verdict with
      is_valid = true;
      backed =
        (if Schema.has_traces db then
           let has_merges = Trace.has_merges db in
           Some (List.map (fun id -> (id, backed_shards db ~has_merges id)) plan.carried)
         else None);
    }

(* {1 Levelling up} *)

let set_essence db soul_id essence ~level ~now =
  Db.run db "UPDATE souls SET essence = ?, level = ?, updated_at = ? WHERE id = ?"
    [ Db.of_text essence; Db.of_int level; Db.of_real now; Db.of_int soul_id ]

let set_generation db id generation ~now =
  Db.run db "UPDATE soul_traits SET generation = ?, updated_at = ? WHERE id = ?"
    [ Db.of_int generation; Db.of_real now; Db.of_int id ]

let id_list ids = Text.concat "," (List.map Num.show ids)
let stored_ids ids = Db.of_text ("[" ^ id_list ids ^ "]")

(** Answers the level reached and warnings. *)
let up ?strict ?limit db soul_id plan (options : Readiness.options) =
  let soul = Soul.get db soul_id in
  let verdict = validate ?strict ?limit db soul_id plan in
  if not verdict.is_valid then
    Fault.raise_ Validation
      (Text.concat " " verdict.errors
      ^ " Level-up plan is invalid. Missing: [" ^ id_list verdict.missing ^ "]. Duplicates: ["
      ^ id_list verdict.duplicate ^ "]. Invalid: [" ^ id_list verdict.invalid ^ "].");
  if
    Config.resolve_readiness db options.readiness <> Legacy
    && Config.resolve_strict db strict
    && not (Readiness.is_ready db soul_id options)
  then Fault.raise_ State ("Soul " ^ Num.show soul_id ^ " is not crystallization-ready.");
  let now = match options.now with Some now -> now | None -> Clock.now () in
  let level = Num.plus soul.level 1 in
  Db.transaction db (fun () ->
      let before =
        Db.all db "SELECT * FROM soul_traits WHERE soul_id = ?" [ Db.of_int soul_id ] (fun row ->
            Json.record (Db.fields row))
      in
      ignore
        (Revision.record db Essence ~entity_id:soul_id ~soul_id ~before:(Some soul.essence)
           ~after:plan.essence (Revision.because "level up") ~now);
      let merge { sources; principle; provenance } =
        let id = Trait.insert db ~soul_id ~principle ~provenance ~generation:level ~now in
        ignore
          (Revision.record db Trait ~entity_id:id ~soul_id ~before:None ~after:principle
             (Revision.because "level up merge") ~now);
        List.iter
          (fun source ->
            Db.run db
              "UPDATE soul_traits SET status = 'consolidated', merged_into = ?, updated_at = ? WHERE id = ?"
              [ Db.of_int id; Db.of_real now; Db.of_int source ])
          sources;
        id
      in
      let merged = List.map merge plan.consolidations in
      List.iter (fun id -> Trait.set_status db id Promoted ~now) plan.promoted;
      List.iter (fun id -> set_generation db id level ~now) plan.carried;
      set_essence db soul_id plan.essence ~level ~now;
      (* No shards fade; saying so tells newer snapshots from those that did not know. *)
      let id =
        Db.insert db
          "INSERT INTO soul_levels (soul_id, level, essence_before, essence_after, traits_consolidated, traits_promoted, traits_carried, traits_merged, created_at, faded_shard_ids, state_before) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, '[]', ?)"
          [
            Db.of_int soul_id;
            Db.of_int level;
            Db.of_text soul.essence;
            Db.of_text plan.essence;
            stored_ids (List.concat_map (fun group -> group.sources) plan.consolidations);
            stored_ids plan.promoted;
            stored_ids plan.carried;
            stored_ids merged;
            Db.of_real now;
            Db.of_text (Json.print (Json.list Fun.id before));
          ]
      in
      let snapshot =
        Db.one db (columns ^ " AND id = ?") [ Db.of_int soul_id; Db.of_int id ] of_row
      in
      (Option.get snapshot, verdict.warnings))

(* {1 And back} *)

(** Puts a trait back the way it was before the level. *)
let restore_trait db soul_id saved ~now =
  let field = Json.get saved in
  let text name = Json.to_text (field name) and id = Json.to_int (field "id") in
  let principle = text "principle" in
  (match Trait.find db id with
  | Some current when current.principle <> principle ->
      ignore
        (Revision.record db Trait ~entity_id:id ~soul_id ~before:(Some current.principle)
           ~after:principle
           (Revision.because "revert level up")
           ~now)
  | _ -> ());
  let merged_into = field "merged_into" in
  Db.run db
    "UPDATE soul_traits SET principle=?, provenance=?, generation=?, status=?, merged_into=?, created_at=?, updated_at=? WHERE id=?"
    [
      Db.of_text principle;
      Db.of_text (text "provenance");
      Db.of_int (Json.to_int (field "generation"));
      Db.of_text (text "status");
      Db.of_int_opt (if Json.is_nullish merged_into then None else Some (Json.to_int merged_into));
      Db.of_real (Json.to_number (field "created_at"));
      Db.of_real (Json.to_number (field "updated_at"));
      Db.of_int id;
    ]

(** Takes the last level back. Merged traits and their citations stay as history. *)
let revert ?(on_warning = ignore) db soul_id ~now =
  let soul = Soul.get db soul_id in
  if soul.level < 2 then
    Fault.raise_ State ("Soul " ^ Num.show soul_id ^ {js| is at level 1 — nothing to revert.|js});
  let last =
    match List.rev (history db soul_id) with
    | last :: _ -> last
    | [] -> Fault.raise_ State ("No level-up history found for soul " ^ Num.show soul_id ^ ".")
  in
  Db.transaction db (fun () ->
      List.iter
        (fun id ->
          Db.run db
            "UPDATE soul_traits SET status = 'active', merged_into = NULL, updated_at = ? WHERE id = ?"
            [ Db.of_real now; Db.of_int id ])
        last.consolidated;
      List.iter (fun id -> Trait.set_status db id Reverted ~now) last.merged;
      List.iter (fun id -> Trait.set_status db id Active ~now) last.promoted;
      let level = Num.plus soul.level (-1) in
      List.iter (fun id -> set_generation db id level ~now) last.carried;
      set_essence db soul_id last.essence_before ~level ~now;
      ignore
        (Revision.record db Essence ~entity_id:soul_id ~soul_id ~before:(Some soul.essence)
           ~after:last.essence_before
           (Revision.because "revert level up")
           ~now);
      let state, faded =
        Option.get
          (Db.one db "SELECT state_before, faded_shard_ids FROM soul_levels WHERE id = ?"
             [ Db.of_int last.id ]
             (fun row ->
               ( Db.text_opt row (Db.col 0 "state_before"),
                 Db.text_opt row (Db.col 1 "faded_shard_ids") )))
      in
      (match state with
      | Some state when state <> "" ->
          List.iter (fun trait -> restore_trait db soul_id trait ~now) (Json.items (Json.parse state))
      | _ -> ());
      (match faded with
      | Some ids ->
          List.iter
            (fun id ->
              Db.run db "UPDATE soul_shards SET status='pending', updated_at=? WHERE id=?"
                [ Db.of_real now; Db.of_int (Json.to_int id) ])
            (Json.items (Json.parse ids))
      | None ->
          on_warning
            "Legacy level snapshot has no faded shard record; restoring uncited faded shards.";
          Db.run db
            "UPDATE soul_shards SET status='pending', updated_at=? WHERE status='faded' AND id NOT IN (SELECT shard_id FROM shard_citations)"
            [ Db.of_real now ]);
      Db.run db "DELETE FROM soul_levels WHERE id = ?" [ Db.of_int last.id ])
