(** The state of one soul at a glance. *)

type t = {
  soul : Soul.t;
  traits : Trait.t list;  (** active ones *)
  trait_limit : float;
  is_full : bool;
  pending : int;
  is_ready : bool;
  check : Readiness.t option;
  freshness : float;  (** share of traits touched within the last 90 days *)
  headroom : float;  (** share of the limit that is free *)
  evidence_ratio : float;
  health : float;  (** the product of the three *)
}

let read ?(trait_limit = Trait.default_limit) db soul_id (options : Readiness.options) =
  let soul = Soul.get db soul_id in
  let traits = Trait.list db soul_id ~status:Active in
  let count = List.length traits in
  let pending = Shard.pending_count db soul_id in
  let check = Readiness.check db soul_id options in
  let now = match options.now with Some now -> now | None -> Clock.now () in
  let is_stale (trait : Trait.t) =
    now -. Num.max trait.created_at trait.updated_at > 90. *. Calendar.day_ms
  in
  let staleness =
    if count = 0 then 0.
    else float_of_int (List.length (List.filter is_stale traits)) /. float_of_int count
  in
  let freshness = 1. -. staleness in
  let headroom = Num.max 0. (1. -. (float_of_int count /. trait_limit)) in
  let evidence_ratio = Num.min 1. (float_of_int pending /. Num.max 1. options.threshold) in
  {
    soul;
    traits;
    trait_limit;
    is_full = float_of_int count >= trait_limit;
    pending;
    is_ready = (match check with Some { is_ready; _ } -> is_ready | None -> false);
    check;
    freshness;
    headroom;
    evidence_ratio;
    health = Num.max 0. (Num.min 1. (freshness *. headroom *. evidence_ratio));
  }
