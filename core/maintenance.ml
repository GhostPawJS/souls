(** Regular care, and reviews that change nothing. *)

type result = { faded : int; ready : (int * Readiness.t) list }

(** Fades shards that did their work and tells which souls are ready to be refined. *)
let run ?threshold db (options : Readiness.options) =
  let now = match options.now with Some now -> now | None -> Clock.now () in
  Db.transaction db (fun () ->
      let faded = Shard.fade_exhausted ?threshold db ~now in
      { faded; ready = Readiness.ready_souls db options })

type review = { id : int; soul_id : int; reason : string option; created_at : float }

(** Notes that somebody looked at the soul and left it as it is. *)
let review_no_change ?reason db soul_id ~now =
  Db.transaction db (fun () ->
      Soul.demand db soul_id;
      let id =
        Db.insert db "INSERT INTO soul_reviews (soul_id,reason,created_at) VALUES (?,?,?)"
          [ Db.of_int soul_id; Db.of_text_opt reason; Db.of_real now ]
      in
      ignore (Soul.stamp_attuned db soul_id ~now);
      { id; soul_id; reason; created_at = now })
