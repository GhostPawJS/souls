(* Any sequence of writes to souls, traits, shards and levels, against a model made of plain lists. *)

open Souls_engine
module Gen = Hunt.Prop.Gen

(* {1 Calls} — few of everything, so that they meet. Some of each is refused: that changes nothing. *)

type soul_input = { name : string; slug : string option; key : string option }
type drop = { content : string; source : string; souls : int list; tags : string list; is_sealed : bool; key : string option }
type proof = { shards : int list; is_strict : bool; operator : string option }

(** What a plan does with each active trait, by place: to the essence, on, or into a group. *)
type fate = Promote | Carry | Group of int | Forget

type call =
  | Create of soul_input
  | Retire of int
  | Awaken of int * string option
  | Stamp of int
  | Update of int * string option * string option * string option option * proof
  | Drop of drop
  | Drop_all of drop list
  | Cite of int * int
  | Withdraw of int * string option * int option
  | Reveal of int list
  | Add of int * string * proof
  | Revise of int * string option * string option * proof
  | Revert of int
  | Reactivate of int * bool
  | Fade of int
  | Up of int * string * fate list * bool
  | Down of int
  | Review of int

let gen_call =
  Gen.(
    let soul = int_range 1 4 and shard = int_range 1 9 and trait = int_range 1 7 in
    let name = oneof_list_weighted [ (4, "Fox"); (4, "Owl"); (4, "Bär"); (4, "Elk"); (1, " ") ] in
    let slug = oneof_list_weighted [ (4, "a"); (4, "b"); (4, "c"); (1, "") ] in
    let principle = oneof_list_weighted [ (5, "ask why"); (5, "ask why first"); (5, "read twice"); (1, "") ] in
    let proof =
      map3 (fun shards is_strict operator -> { shards = List.sort_uniq compare shards; is_strict; operator })
        (list_size (int_range 0 2) shard)
        (oneof_list_weighted [ (3, false); (1, true) ])
        (option ~ratio:0.2 (oneof_list [ "max"; " " ]))
    in
    let drop =
      map3
        (fun content (source, souls, tags) (is_sealed, key) ->
          { content; source; souls = List.sort_uniq compare souls; tags; is_sealed; key })
        (oneof_list_weighted [ (4, "asks why"); (4, " asks  why first "); (4, "reads twice"); (1, "\n") ])
        (triple
           (oneof_list [ "chat"; "mail" ])
           (list_size (oneof_list_weighted [ (5, 1); (4, 2); (1, 0) ]) (int_range 1 3))
           (list_size (int_range 0 2) (oneof_list [ "Work"; "work "; "home"; "" ])))
        (pair (oneof_list_weighted [ (4, false); (1, true) ]) (option ~ratio:0.2 (oneof_list [ "k"; "l" ])))
    in
    let fate = oneof_list_weighted [ (3, Promote); (3, Carry); (3, Group 0); (2, Group 1); (1, Forget) ] in
    oneof_weighted
      [
        (2, map3 (fun name slug key -> Create { name; slug; key }) name (option slug) (option ~ratio:0.3 (oneof_list [ "x"; "y" ])));
        (1, map (fun id -> Retire id) soul);
        (2, map2 (fun id name -> Awaken (id, name)) soul (option ~ratio:0.4 name));
        (1, map (fun id -> Stamp id) soul);
        ( 2,
          map3 (fun (id, name) (essence, slug) proof -> Update (id, name, essence, slug, proof))
            (pair soul (option ~ratio:0.3 name))
            (pair (option (oneof_list [ "Reads."; "Asks."; "null" ])) (option ~ratio:0.3 (option slug)))
            proof );
        (6, map (fun drop -> Drop drop) drop);
        (1, map (fun drops -> Drop_all drops) (list_size (int_range 0 3) drop));
        (3, map2 (fun shard trait -> Cite (shard, trait)) shard trait);
        (2, map3 (fun id reason by -> Withdraw (id, reason, by)) shard (option (oneof_list [ "wrong"; " " ])) (option ~ratio:0.4 shard));
        (1, map (fun ids -> Reveal ids) (list_size (int_range 0 3) shard));
        (6, map3 (fun soul principle proof -> Add (soul, principle, proof)) (int_range 1 3) principle proof);
        ( 2,
          map3 (fun id (principle, provenance) proof -> Revise (id, principle, provenance, proof))
            trait (pair (option principle) (option ~ratio:0.3 (oneof_list [ "seen"; "seen again"; " " ]))) proof );
        (1, map (fun id -> Revert id) trait);
        (2, map2 (fun id strict -> Reactivate (id, strict)) trait bool);
        (1, map (fun threshold -> Fade threshold) (int_range 1 2));
        ( 4,
          map3 (fun soul (essence, strict) fates -> Up (soul, essence, fates, strict))
            (int_range 1 3)
            (pair (oneof_list_weighted [ (6, "Better."); (1, "") ]) (oneof_list_weighted [ (4, false); (1, true) ]))
            (list_size (return 5) fate) );
        (2, map (fun soul -> Down soul) (int_range 1 3));
        (1, map (fun soul -> Review soul) soul);
      ])

let show_call call =
  let open Hunt.Prop.Print in
  let id = string_of_int and ids = list int and maybe = option string in
  let proof { shards; is_strict; operator } = Printf.sprintf "shards %s strict %b by %s" (ids shards) is_strict (maybe operator) in
  let drop { content; source; souls; tags; is_sealed; key } =
    Printf.sprintf "%S from %s to %s tags %s sealed %b key %s" content source (ids souls) (list string tags) is_sealed (maybe key)
  in
  let fate = function Promote -> "promote" | Carry -> "carry" | Group n -> "group " ^ id n | Forget -> "forget" in
  String.concat " "
    (match call with
    | Create { name; slug; key } -> [ "create"; string name; maybe slug; maybe key ]
    | Retire soul -> [ "retire"; id soul ]
    | Awaken (soul, name) -> [ "awaken"; id soul; maybe name ]
    | Stamp soul -> [ "stamp"; id soul ]
    | Update (soul, name, essence, slug, p) ->
        [ "update"; id soul; maybe name; maybe essence; option maybe slug; proof p ]
    | Drop d -> [ "drop"; drop d ]
    | Drop_all drops -> [ "drop all"; list drop drops ]
    | Cite (shard, trait) -> [ "cite"; id shard; id trait ]
    | Withdraw (shard, reason, by) -> [ "withdraw"; id shard; maybe reason; option int by ]
    | Reveal shards -> [ "reveal"; ids shards ]
    | Add (soul, principle, p) -> [ "add"; id soul; string principle; proof p ]
    | Revise (trait, principle, provenance, p) -> [ "revise"; id trait; maybe principle; maybe provenance; proof p ]
    | Revert trait -> [ "revert"; id trait ]
    | Reactivate (trait, strict) -> [ "reactivate"; id trait; bool strict ]
    | Fade threshold -> [ "fade"; id threshold ]
    | Up (soul, essence, fates, strict) -> [ "up"; id soul; string essence; list fate fates; bool strict ]
    | Down soul -> [ "down"; id soul ]
    | Review soul -> [ "review"; id soul ])

(* {1 The model} *)

type soul = {
  id : int;
  name : string;
  slug : string option;
  key : string option;
  essence : string;
  level : int;
  updated : float;
  deleted : float option;
  attuned : float option;
}

type trait = {
  id : int;
  soul : int;
  principle : string;
  provenance : string;
  generation : int;
  status : Trait.status;
  into : int option;
  updated : float;
}

type shard = {
  id : int;
  content : string;
  source : string;
  souls : int list;
  tags : string list;
  is_sealed : bool;
  is_faded : bool;
  key : string option;
  cited : int list;
  withdrawn : (string option * int option) option;
  created : float;
  updated : float;
}

type revision = { entity : Revision.entity; entity_id : int; before : string option; after : string; shards : int list }

type level = { soul : int; number : int; before : string; traits : trait list; consolidated : int list; promoted : int list; carried : int list; merged : int list }

type store = {
  all_souls : soul list;
  all_traits : trait list;
  all_shards : shard list;
  history : (int * revision) list;  (** by soul, the latest first *)
  levels : level list;  (** the latest first *)
  reviews : (int * float) list;
}

exception Refused

let limit = 4
let refuse_if condition = if condition then raise Refused
let blank text = String.trim text = ""
let is_blank = Option.fold ~none:false ~some:blank
let next_id ids = 1 + List.fold_left max 0 ids
let pick ids id list = match List.find_opt (fun item -> ids item = id) list with Some item -> item | None -> raise Refused
let the_soul store id = pick (fun (soul : soul) -> soul.id) id store.all_souls
let the_trait store id = pick (fun (trait : trait) -> trait.id) id store.all_traits
let the_shard store id = pick (fun (shard : shard) -> shard.id) id store.all_shards
let set_soul store (soul : soul) = { store with all_souls = List.map (fun (s : soul) -> if s.id = soul.id then soul else s) store.all_souls }
let set_trait store (trait : trait) = { store with all_traits = List.map (fun (t : trait) -> if t.id = trait.id then trait else t) store.all_traits }
let set_shard store (shard : shard) = { store with all_shards = List.map (fun (s : shard) -> if s.id = shard.id then shard else s) store.all_shards }
let active store soul = List.filter (fun (trait : trait) -> trait.soul = soul && trait.status = Active) store.all_traits
let note store soul entity entity_id ?before ?(shards = []) after = { store with history = (soul, { entity; entity_id; before; after; shards }) :: store.history }

let options now = { Readiness.defaults with now = Some now; threshold = 3.; min_cluster_size = 2.; min_spread_days = 1. }

let is_ready store soul ~now =
  let (soul : soul) = the_soul store soul in
  let options = options now in
  let shards =
    List.filter
      (fun (shard : shard) ->
        List.mem soul.id shard.souls && shard.withdrawn = None && (not shard.is_faded) && (not shard.is_sealed)
        && shard.created > now -. (options.expiry_days *. Sample.day))
      store.all_shards
  in
  soul.deleted = None
  && List.exists (fun shard -> shard.created > Option.value soul.attuned ~default:0.) shards
  &&
  let plain ({ content; source; created; _ } : shard) : Plain.shard = { content; source; occurred = created; inserted = created; traces = [] } in
  match Plain.readiness (List.map plain shards) options with `Ready _ -> true | _ -> false

let check_free store ?name ?slug ?key ~except () =
  let others = List.filter (fun (soul : soul) -> soul.id <> except) store.all_souls in
  let awake = List.filter (fun (soul : soul) -> soul.deleted = None) others in
  let is_taken value of_soul souls = value <> None && List.exists (fun soul -> of_soul soul = value) souls in
  refuse_if
    (is_taken key (fun (soul : soul) -> soul.key) others
    || is_taken name (fun (soul : soul) -> Some soul.name) awake
    || is_taken slug (fun (soul : soul) -> soul.slug) awake)

let demand_shards store ids = List.iter (fun id -> refuse_if ((the_shard store id).withdrawn <> None)) ids

(** Strict changes need evidence and a soul that is ready, or someone who answers for them. *)
let gate store soul proof ~now =
  let is_operated = match proof.operator with Some operator -> not (blank operator) | None -> false in
  refuse_if (proof.is_strict && (not is_operated) && (proof.shards = [] || not (is_ready store soul ~now)))

let cite store ~trait id =
  demand_shards store [ id ];
  let shard = the_shard store id in
  set_shard store { shard with cited = List.sort_uniq compare (trait :: shard.cited) }

let tidy_tags tags =
  List.fold_left
    (fun known tag -> let tag = String.trim (String.lowercase_ascii tag) in if tag = "" || List.mem tag known then known else known @ [ tag ])
    [] tags

let tidy text = String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' text))

let drop (store : store) ({ content; source; souls; tags; is_sealed; key } : drop) ~now =
  match List.find_opt (fun (shard : shard) -> key <> None && shard.key = key) store.all_shards with
  | Some shard -> (store, shard.id)
  | None ->
      refuse_if (blank content || souls = []);
      List.iter (fun id -> ignore (the_soul store id)) souls;
      let id = next_id (List.map (fun (shard : shard) -> shard.id) store.all_shards) in
      let shard =
        { id; content = tidy content; source; souls; tags = List.sort compare (tidy_tags tags); is_sealed; is_faded = false; key; cited = []; withdrawn = None; created = now; updated = now }
      in
      ({ store with all_shards = store.all_shards @ [ shard ] }, id)

let plan_of traits fates : Level.group list * int list * int list =
  let traits = List.mapi (fun index (trait : trait) -> (trait.id, Option.value (List.nth_opt fates index) ~default:Carry)) traits in
  let having fate = List.filter_map (fun (id, its) -> if its = fate then Some id else None) traits in
  let group n =
    match having (Group n) with
    | [] -> []
    | sources -> [ { Level.sources; principle = "merged " ^ string_of_int n; provenance = "level" } ]
  in
  (group 0 @ group 1, having Promote, having Carry)

let new_trait store ~soul ~principle ~provenance ~generation ~now =
  let id = next_id (List.map (fun (trait : trait) -> trait.id) store.all_traits) in
  let trait = { id; soul; principle; provenance; generation; status = Active; into = None; updated = now } in
  ({ store with all_traits = store.all_traits @ [ trait ] }, id)

let level_up store soul essence fates strict ~now =
  refuse_if (blank essence);
  let was = the_soul store soul in
  let before = active store soul in
  let groups, promoted, carried = plan_of before fates in
  refuse_if (List.exists (fun (trait : trait) ->
      not (List.mem trait.id (promoted @ carried @ List.concat_map (fun (g : Level.group) -> g.sources) groups))) before);
  (* Plans of one trait each never add any, so the limit does not matter here. *)
  refuse_if (strict && not (is_ready store soul ~now));
  let traits = List.filter (fun (trait : trait) -> trait.soul = soul) store.all_traits in
  let number = was.level + 1 in
  let store = note store soul Essence soul ~before:was.essence essence in
  let change ids f store = List.fold_left (fun store id -> set_trait store { (f (the_trait store id)) with updated = now }) store ids in
  let merge (store, merged) ({ sources; principle; provenance } : Level.group) =
    let store, id = new_trait store ~soul ~principle ~provenance ~generation:number ~now in
    let store = note store soul Trait id principle in
    (change sources (fun trait -> { trait with status = Consolidated; into = Some id }) store, merged @ [ id ])
  in
  let store, merged = List.fold_left merge (store, []) groups in
  let store =
    change promoted (fun trait -> { trait with status = Promoted }) store
    |> change carried (fun trait -> { trait with generation = number })
  in
  let consolidated = List.concat_map (fun (g : Level.group) -> g.sources) groups in
  let level = { soul; number; before = was.essence; traits; consolidated; promoted; carried; merged } in
  ({ (set_soul store { was with essence; level = number; updated = now }) with levels = level :: store.levels }, number)

let level_down store soul ~now =
  let was = the_soul store soul in
  match List.partition (fun level -> level.soul = soul) store.levels with
  | [], _ -> raise Refused
  | last :: older, others ->
      let store = note store soul Essence soul ~before:was.essence last.before in
      let store =
        List.fold_left (fun store id -> set_trait store { (the_trait store id) with status = Reverted; updated = now }) store last.merged
      in
      let restore store (old : trait) =
        let current = the_trait store old.id in
        let store = if current.principle = old.principle then store else note store soul Trait old.id ~before:current.principle old.principle in
        set_trait store old
      in
      let store = List.fold_left restore store last.traits in
      let store = set_soul store { was with essence = last.before; level = was.level - 1; updated = now } in
      ({ store with levels = older @ others }, was.level - 1)

(** The new store and what the call answers with, mostly an id. *)
let model store call ~now =
  match call with
  | Create { name; slug; key } ->
      refuse_if (blank name || is_blank slug);
      check_free store ~name ?slug ?key ~except:0 ();
      let id = next_id (List.map (fun (soul : soul) -> soul.id) store.all_souls) in
      let soul = { id; name; slug; key; essence = "New."; level = 1; updated = now; deleted = None; attuned = None } in
      ({ store with all_souls = store.all_souls @ [ soul ] }, id)
  | Retire id ->
      let soul = the_soul store id in
      refuse_if (soul.deleted <> None);
      (set_soul store { soul with deleted = Some now; updated = now }, id)
  | Awaken (id, name) ->
      let soul = the_soul store id in
      refuse_if (soul.deleted = None || is_blank name);
      let name = Option.value name ~default:soul.name in
      check_free store ~name ?slug:soul.slug ~except:id ();
      (set_soul store { soul with deleted = None; name; updated = now }, id)
  | Stamp id -> (set_soul store { (the_soul store id) with attuned = Some now; updated = now }, id)
  | Review id ->
      let store = set_soul store { (the_soul store id) with attuned = Some now; updated = now } in
      ({ store with reviews = (id, now) :: store.reviews }, id)
  | Update (id, name, essence, slug, proof) ->
      let soul = the_soul store id in
      refuse_if (is_blank name || essence = Some "null" || is_blank (Option.join slug));
      check_free store ?name ?slug:(Option.join slug) ~except:id ();
      let store =
        match essence with
        | Some essence when essence <> soul.essence ->
            gate store id proof ~now;
            demand_shards store proof.shards;
            note store id Essence id ~before:soul.essence ~shards:proof.shards essence
        | _ -> store
      in
      ( set_soul store
          {
            soul with
            name = Option.value name ~default:soul.name;
            essence = Option.value essence ~default:soul.essence;
            slug = Option.value slug ~default:soul.slug;
            updated = now;
          },
        id )
  | Drop input -> drop store input ~now
  | Drop_all inputs ->
      (List.fold_left (fun store input -> fst (drop store input ~now)) store inputs, List.length inputs)
  | Cite (id, trait) ->
      demand_shards store [ id ];
      ignore (the_trait store trait);
      (cite store ~trait id, 0)
  | Withdraw (id, reason, by) ->
      let shard = the_shard store id in
      refuse_if (shard.withdrawn <> None);
      (match by with
      | Some other -> refuse_if (other = id || (the_shard store other).withdrawn <> None)
      | None -> refuse_if (reason = None || is_blank reason));
      (set_shard store { shard with withdrawn = Some (reason, by); updated = now }, id)
  | Reveal ids ->
      let is_named (shard : shard) = List.mem shard.id ids in
      ( { store with all_shards = List.map (fun shard -> if is_named shard then { shard with is_sealed = false; updated = now } else shard) store.all_shards },
        List.length (List.filter is_named store.all_shards) )
  | Add (soul, principle, proof) ->
      refuse_if (blank principle);
      let { level = generation; _ } = the_soul store soul in
      refuse_if (List.length (active store soul) >= limit);
      gate store soul proof ~now;
      let store, id = new_trait store ~soul ~principle ~provenance:"seen" ~generation ~now in
      let store = List.fold_left (cite ~trait:id) store proof.shards in
      (note store soul Trait id principle, id)
  | Revise (id, principle, provenance, _) ->
      let trait = the_trait store id in
      refuse_if (is_blank principle || is_blank provenance);
      let after =
        {
          trait with
          principle = Option.value principle ~default:trait.principle;
          provenance = Option.value provenance ~default:trait.provenance;
        }
      in
      let store =
        if after = trait then store else note store trait.soul Trait id ~before:trait.principle after.principle
      in
      (set_trait store { after with updated = now }, id)
  | Revert id ->
      let trait = the_trait store id in
      refuse_if (trait.status <> Active);
      (set_trait store { trait with status = Reverted; updated = now }, id)
  | Reactivate (id, strict) ->
      let trait = the_trait store id in
      refuse_if (trait.status = Active || (strict && List.length (active store trait.soul) >= limit));
      (set_trait store { trait with status = Active; updated = now }, id)
  | Fade threshold ->
      let is_spent (shard : shard) = (not shard.is_faded) && List.length shard.cited >= threshold in
      ( { store with all_shards = List.map (fun shard -> if is_spent shard then { shard with is_faded = true; updated = now } else shard) store.all_shards },
        List.length (List.filter is_spent store.all_shards) )
  | Up (soul, essence, fates, strict) -> level_up store soul essence fates strict ~now
  | Down soul -> level_down store soul ~now

(* {1 The engine} *)

let engine db call ~now =
  let limit = float_of_int limit in
  let evidence { shards; is_strict; operator } : Refine.evidence =
    { shard_ids = shards; operator; reason = None; strict = Some is_strict; check = options now }
  in
  let input ({ content; source; souls; tags; is_sealed; key } : drop) = Sample.shard ~source ~tags ~is_sealed ?key ~now ~souls content in
  match call with
  | Create { name; slug; key } -> (Soul.create db { name; essence = "New."; description = "Someone"; slug; external_id = key } ~now).id
  | Retire id -> (Soul.retire db id ~now).id
  | Awaken (id, name) -> (Soul.awaken db id ?name ~now ()).id
  | Stamp id -> (Soul.stamp_attuned db id ~now).id
  | Review id -> (Maintenance.review_no_change db id ~now).soul_id
  | Update (id, name, essence, slug, proof) ->
      let slug = match slug with None -> Refine.Keep | Some slug -> Set slug in
      (fst (Refine.update db id { name; essence; description = None; slug; external_id = Keep } (evidence proof))).id
  | Drop drop -> (Drop.one db (input drop) (options now)).shard.id
  | Drop_all drops -> List.length (fst (Drop.many db (List.map input drops) (options now)))
  | Cite (id, trait_id) -> Shard.cite db id ~trait_id ~now; 0
  | Withdraw (id, reason, by) -> (Shard.withdraw ?reason ?by db id ~now).id
  | Reveal ids -> List.length (Shard.reveal db ids ~now)
  | Add (soul, principle, proof) -> (fst (Refine.add_trait ~limit db soul ~principle ~provenance:"seen" (evidence proof))).id
  | Revise (id, principle, provenance, proof) -> (Refine.revise_trait ?principle ?provenance db id (Refine.cause (evidence proof)) ~now).id
  | Revert id -> (Trait.revert db id ~now).id
  | Reactivate (id, strict) -> (fst (Trait.reactivate ~strict ~limit db id ~now)).id
  | Fade threshold -> Shard.fade_exhausted ~threshold:(float_of_int threshold) db ~now
  | Up (soul, essence, fates, strict) ->
      let ids = List.sort (fun (a : Trait.t) (b : Trait.t) -> compare a.id b.id) (Trait.list ~status:Active db soul) in
      let as_model (trait : Trait.t) = { id = trait.id; soul; principle = ""; provenance = ""; generation = 0; status = Active; into = None; updated = 0. } in
      let consolidations, promoted, carried = plan_of (List.map as_model ids) fates in
      (fst (Level.up ~strict ~limit db soul { essence; consolidations; promoted; carried } (options now))).level
  | Down soul -> Level.revert db soul ~now; (Soul.get db soul).level

let stored db =
  let ids table = Db.all db ("SELECT id FROM " ^ table ^ " ORDER BY id") [] (fun row -> Db.int row 0) in
  let souls = List.map (Soul.get db) (ids "souls") in
  ( List.map
      (fun (s : Soul.t) ->
        { id = s.id; name = s.name; slug = s.slug; key = s.external_id; essence = s.essence; level = s.level;
          updated = s.updated_at; deleted = s.deleted_at; attuned = s.last_attuned_at })
      souls,
    List.map
      (fun id ->
        let t = Trait.get db id in
        { id; soul = t.soul_id; principle = t.principle; provenance = t.provenance; generation = t.generation;
          status = t.status; into = t.merged_into; updated = t.updated_at })
      (ids "soul_traits"),
    List.map
      (fun id ->
        let s = Shard.get db id in
        let withdrawn = Option.map (fun _ -> (s.withdrawal_reason, s.superseded_by)) s.withdrawn_at in
        { id; content = s.content; source = s.source; souls = List.sort compare s.soul_ids; tags = List.sort compare s.tags;
          is_sealed = s.is_sealed; is_faded = s.is_faded; key = s.idempotency_key; cited = List.sort compare s.trait_ids;
          withdrawn; created = s.created_at; updated = s.updated_at })
      (ids "soul_shards") )

(* {1 What must always hold} *)

(** What the views derive, worked out from the model. *)
let views_agree db store ~now =
  let check name (soul : soul) holds = Hunt.Unit.check (Printf.sprintf "%s of soul %d" name soul.id) holds in
  List.iter
    (fun (soul : soul) ->
      let owned = List.filter (fun (shard : shard) -> List.mem soul.id shard.souls) store.all_shards in
      let counted = List.filter (fun shard -> shard.withdrawn = None && not shard.is_faded) owned in
      let pending = List.filter (fun shard -> not shard.is_sealed) counted in
      let count = List.length in
      let having key values shards = List.for_all (fun (value, n) -> n = count (List.filter (key value) shards)) values in
      let sum = List.fold_left (fun sum (_, n) -> sum + n) 0 in
      check "history" soul
        (List.map
           (fun (r : Revision.t) -> { entity = r.entity; entity_id = r.entity_id; before = r.old_text; after = r.new_text; shards = r.shard_ids })
           (Revision.history ~soul_id:soul.id ~limit:1000. db)
        = List.filter_map (fun (id, revision) -> if id = soul.id then Some revision else None) store.history);
      check "levels" soul
        (List.rev_map (fun (l : Level.t) -> (l.level, l.essence_before, l.consolidated, l.promoted, l.carried, l.merged)) (Level.history db soul.id)
        = List.filter_map
            (fun l -> if l.soul = soul.id then Some (l.number, l.before, l.consolidated, l.promoted, l.carried, l.merged) else None)
            store.levels);
      check "pending shards" soul (Shard.pending_count db soul.id = count pending);
      let listed = Shard.list db { Shard.any with soul_id = Some soul.id } ~now in
      check "list" soul
        (List.sort compare (List.map (fun (s : Shard.t) -> s.id) listed) = List.map (fun (s : shard) -> s.id) pending);
      let sources = Shard.by_source ~soul_id:soul.id db and tags = Shard.by_tag ~soul_id:soul.id db in
      check "sources" soul (sum sources = count counted && having (fun source shard -> shard.source = source) sources counted);
      check "tags" soul
        (sum tags = List.fold_left (fun sum shard -> sum + count shard.tags) 0 counted
        && having (fun tag shard -> List.mem tag shard.tags) tags counted);
      check "found by words" soul
        (Shard.count ~query:"twice" db { Shard.any with soul_id = Some soul.id } ~now
        = count (List.filter (fun shard -> shard.content = "reads twice") owned));
      check "readiness" soul (Readiness.is_ready db soul.id (options now) = is_ready store soul.id ~now);
      check "reviews" soul
        (List.map (fun (r : Maintenance.review) -> (r.soul_id, r.created_at)) (Maintenance.reviews db soul.id)
        = List.filter (fun (id, _) -> id = soul.id) store.reviews);
      let text = Publication.render db soul.id Publication.plain in
      check "prompt" soul
        (Text.contains text soul.essence && Text.contains text soul.name
        && List.for_all (fun (trait : trait) -> Text.contains text ("- " ^ trait.principle)) (active store soul.id)
        && Text.contains text "\n- " = (active store soul.id <> [])))
    store.all_souls;
  true

let nothing = { all_souls = []; all_traits = []; all_shards = []; history = []; levels = []; reviews = [] }

let run calls =
  Sample.with_db (fun db ->
      let step (store, index) call =
        let now = Sample.start +. (float_of_int index *. 0.6 *. Sample.day) in
        let store, expected =
          match model store call ~now with next, answer -> (next, Some answer) | exception Refused -> (store, None)
        in
        let got =
          match engine db call ~now with
          | answer -> Some answer
          (* A citation for a trait that is not there breaks a foreign key. *)
          | exception Fault.Storage _ when (match call with Cite _ -> true | _ -> false) -> None
          | exception (Fault.Souls _) -> None
        in
        Hunt.Unit.check_eq "the answer" ~expected ~got;
        Hunt.Unit.check_eq "what is stored" ~expected:(store.all_souls, store.all_traits, store.all_shards) ~got:(stored db);
        (store, index + 1)
      in
      let store, index = List.fold_left step (nothing, 0) calls in
      Sample.is_sound db && views_agree db store ~now:(Sample.start +. (float_of_int index *. 0.6 *. Sample.day)))

(** Something to begin with; a random call would mostly ask for what is not there. *)
let furnished =
  let drop content source souls = Drop { content; source; souls; tags = [ "work" ]; is_sealed = false; key = None } in
  let free = { shards = [ 1 ]; is_strict = false; operator = None } in
  [
    Create { name = "Fox"; slug = Some "a"; key = None };
    Create { name = "Owl"; slug = None; key = Some "x" };
    Create { name = "Elk"; slug = None; key = None };
    drop "asks why" "chat" [ 1 ];
    drop "asks why first" "mail" [ 1; 2 ];
    drop "asks why" "mail" [ 1; 2; 3 ];
    Add (1, "ask why", free);
    Add (1, "read twice", free);
    Add (2, "ask why first", free);
  ]

let%prop "any calls leave what the model says [budget 20s: a database and up to 60 writes, 300 times]" =
  Hunt.Prop.forall ~count:300
    ~print:(fun calls -> String.concat "\n" (List.map show_call calls))
    Gen.(list_size (int_range 1 50) gen_call)
    (fun calls -> run (furnished @ calls))
