(* Likeness, clusters and readiness against their definitions. *)

open Souls_engine
open Hunt.Prop

let text = Gen.(oneof_weighted [ (6, Sample.words 0 5); (1, string) ])
let valid = Gen.map Unicode.well_formed text

let%prop "likeness is the share of common trigrams [budget 1s: 1,000 pairs]" =
  agree ~count:1000 ~print:Print.(pair string string) ~show:Print.float (Gen.pair valid valid)
    (fun (a, b) -> Plain.likeness a b)
    (fun (a, b) -> Similar.texts a b)

let%prop "clusters are what is connected, in order [budget 4s: 400 groups, every pair compared]" =
  agree ~count:400
    ~print:Print.(triple (list string) float (list (pair int int)))
    ~show:Print.(list (list int))
    Gen.(
      triple
        (list_size (int_range 0 14) valid)
        (oneof_list [ -1.; 0.; 0.1; 0.2; 0.35; 0.5; 0.9; 1.; 1.5 ])
        (list_size (int_range 0 3) (pair (int_range 0 13) (int_range 0 13))))
    (fun (texts, threshold, links) ->
      Plain.clusters (Array.of_list texts) ~threshold ~linked:(fun a b ->
          List.mem (a, b) links || List.mem (b, a) links))
    (fun (texts, threshold, links) ->
      let count = List.length texts in
      let linked at =
        List.filter (( > ) count)
          (List.concat_map
             (fun (a, b) -> (if a = at then [ b ] else []) @ if b = at then [ a ] else [])
             links)
      in
      Similar.clusters (Array.of_list texts) ~threshold ~linked)

(* {1 Readiness} *)

type drop = {
  content : string;
  source : string;
  at : int;  (** days after the start *)
  before : int option;  (** days before that it happened *)
  traces : int list;
}

let gen_drop =
  Gen.(
    map3
      (fun content source (at, before, traces) -> { content; source; at; before; traces })
      (Sample.words 1 4)
      (oneof_list [ "chat"; "mail"; "call" ])
      (triple (int_range 0 6) (option ~ratio:0.4 (int_range 0 5)) (list_size (int_range 0 1) (int_range 1 3))))

let gen_options =
  Gen.(
    map3
      (fun (size, sources) (days, threshold) likeness ->
        {
          Readiness.defaults with
          min_cluster_size = float_of_int size;
          min_source_diversity = float_of_int sources;
          min_spread_days = days;
          threshold = float_of_int threshold;
          cluster_threshold = likeness;
          now = Some (Sample.start +. (10. *. Sample.day));
        })
      (pair (int_range 1 4) (int_range 1 3))
      (pair (oneof_list [ 0.; 1.; 2.5; 4. ]) (int_range 0 5))
      (oneof_list [ 0.; 0.2; 0.4; 0.8; 1. ]))

let show_drop { content; source; at; before; traces } =
  Printf.sprintf "%S from %s on day %d (%s before) traces %s" content source at
    (Option.fold before ~none:"not" ~some:string_of_int)
    (Print.(list int) traces)

let show_options (o : Readiness.options) =
  Printf.sprintf "size %g sources %g spread %g threshold %g likeness %g" o.min_cluster_size o.min_source_diversity
    o.min_spread_days o.threshold o.cluster_threshold

let%prop "a soul is ready when its evidence says so [budget 10s: 300 databases]" =
  forall ~count:300
    ~print:(fun (drops, options) -> String.concat "\n" (show_options options :: List.map show_drop drops))
    Gen.(pair (list_size (int_range 0 9) gen_drop) gen_options)
    (fun (drops, options) ->
      Sample.with_db (fun db ->
          let soul = Sample.soul db "Fox" in
          let record text : Trace.t =
            Trace_change.record db (Sample.trace text [ (soul, Owner) ]) (Sample.at Sample.start)
          in
          let traces = List.map record [ "one"; "two"; "three" ] in
          (* The third does not count, as it was dropped. *)
          ignore
            (Trace_change.settle db (List.nth traces 2).id { state = Dropped; reason = "no"; at = None }
               (Sample.at Sample.start));
          let time days = Sample.start +. (float_of_int days *. Sample.day) in
          List.iter
            (fun { content; source; at; before; traces } ->
              let occurred_at = Option.map (fun days -> time (at - days)) before in
              ignore
                (Drop.one db
                   (Sample.shard ~source ?occurred_at ~trace_ids:traces ~now:(time at) ~souls:[ soul ] content)
                   { Readiness.defaults with threshold = infinity }))
            drops;
          let shards =
            List.map
              (fun { content; source; at; before; traces } : Plain.shard ->
                {
                  content;
                  source;
                  occurred = time (at - Option.value before ~default:0);
                  inserted = time at;
                  traces = List.filter (( > ) 3) traces;
                })
              drops
          in
          let expected = Plain.readiness shards options in
          let got =
            match Readiness.check db soul options with
            | None -> `Nothing
            | Some { is_ready = true; clusters; convergence = Some c; _ } -> `Ready (clusters, c.converged, c.largest)
            | Some { clusters = 0; _ } -> `Not_spread
            | Some { clusters; _ } -> `Not_converged clusters
          in
          let show = function
            | `Nothing -> "nothing"
            | `Not_spread -> "not spread"
            | `Not_converged n -> Printf.sprintf "%d clusters, none converged" n
            | `Ready (a, b, c) -> Printf.sprintf "%d clusters, %d converged, largest %d" a b c
          in
          Hunt.Unit.check (show expected ^ " / " ^ show got) (expected = got);
          Readiness.is_ready db soul options = (match got with `Ready _ -> true | _ -> false)))
