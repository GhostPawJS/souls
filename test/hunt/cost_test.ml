(* Work must grow with the data at most as fast as the task does. *)

open Hunt.Unit
open Souls_engine

let median work = median_ms ~runs:3 work

(** One soul with shards of the variety of real ones, and as many traces. *)
let filled count =
  let db = Sample.fresh () in
  let soul = Sample.soul db "Fox" and other = Sample.soul db "Owl" in
  let words = [| "asks"; "deploys"; "reviews"; "why"; "before"; "friday"; "server"; "reads"; "slowly"; "tests" |] in
  let text i =
    let word k = words.((i / k) mod Array.length words) in
    Printf.sprintf "%s %d %s %s %d %s" (word 1) (i mod 97) (word 10) (word 100) i (word 7)
  in
  let nobody_is_ready = { Readiness.defaults with threshold = infinity } in
  Db.transaction db (fun () ->
      for i = 1 to count do
        let now = Sample.start +. (float_of_int i *. 60_000.) in
        let source = [| "chat"; "mail"; "call" |].(i mod 3) in
        let tags = [ "tag" ^ string_of_int (i mod 20) ] in
        ignore (Drop.one db (Sample.shard ~source ~tags ~now ~souls:[ soul ] (text i)) nobody_is_ready);
        let input = { (Sample.trace (text i) [ (soul, Owner); (other, Counterpart) ]) with tags; due_at = Some (At now) } in
        ignore (Trace_change.record db input (Sample.at now))
      done);
  db

let small = lazy (filled 500)
let large = lazy (filled 4000)

(** Eight times the data may take [limit] times as long, where quadratic work would take 64 times.
    Another program can disturb a measurement but not several, so a bad one is repeated. *)
let rec is_linear ?(limit = 20.) ?(attempts = 4) name small large =
  let before = Float.max 0.05 (median small) and after = median large in
  if after > limit *. before then
    if attempts > 1 then is_linear ~limit ~attempts:(attempts - 1) name small large
    else fail (Printf.sprintf "%s: %.2f ms, then %.2f ms" name before after)

let grows name work =
  is_linear name (fun () -> ignore (work (Lazy.force small))) (fun () -> ignore (work (Lazy.force large)))

let now = Sample.start +. (4000. *. 60_000.)
let soul = { Shard.any with soul_id = Some 1 }
let all = { Trace_list.any with context = Sample.at now }

let%test_unit "lists, counts and searches of shards [budget 10s: fills two databases]" =
  grows "list" (fun db -> Shard.list db soul ~now);
  grows "last page" (fun db -> Shard.page db { soul with offset = 450. } ~now);
  grows "search" (fun db -> Shard.page ~query:"asks friday" db soul ~now);
  grows "tags" (fun db -> Shard.by_tag ~soul_id:1 db);
  grows "souls" Shard.by_soul

let%test_unit "readiness and evidence [budget 20s: every shard is clustered]" =
  let options = { Readiness.defaults with now = Some now; min_spread_days = 0. } in
  grows "readiness" (fun db -> Readiness.check db 1 options);
  grows "report" (fun db -> Evidence.report db 1 Evidence.defaults ~now);
  grows "profile" (fun db -> Profile.read db 1 options)

let%test_unit "lists, searches and statistics of traces [budget 20s: many calls]" =
  grows "list" (fun db -> Trace_list.list db all);
  grows "due" (fun db -> Trace_list.due db all);
  grows "search" (fun db -> Trace_list.search db "friday" all);
  grows "stats" (fun db -> Trace_report.stats db all);
  grows "changes" (fun db -> Trace_report.changed_since db (At Sample.start) all)

let%test_unit "a shard more costs the same however many there are, unless the soul is ready [budget 2s: a few drops]" =
  let drop db = Drop.one db (Sample.shard ~now ~souls:[ 2 ] "one more") Readiness.defaults in
  is_linear ~limit:4. "drop" (fun () -> ignore (drop (Lazy.force small))) (fun () -> ignore (drop (Lazy.force large)))

let%test_unit "a soul with little evidence does not pay for the others [budget 2s: a few counts]" =
  let same name work =
    is_linear ~limit:4. name
      (fun () -> for _ = 1 to 50 do ignore (work (Lazy.force small)) done)
      (fun () -> for _ = 1 to 50 do ignore (work (Lazy.force large)) done)
  in
  same "readiness" (fun db -> Readiness.check db 2 { Readiness.defaults with now = Some now });
  same "pending" (fun db -> Shard.pending_count db 2);
  same "sources" (fun db -> List.length (Shard.by_source ~soul_id:2 db));
  same "tags" (fun db -> List.length (Shard.by_tag ~soul_id:2 db))

let%test_unit "a prompt and a page of one soul do not pay for the shards of others [budget 2s: a few prompts]" =
  let with_trait filled =
    let db = Lazy.force filled in
    let shard = (Drop.one db (Sample.shard ~now ~souls:[ 2 ] "cited") Readiness.defaults).shard.id in
    let evidence = { Refine.shard_ids = [ shard ]; operator = None; reason = None; strict = None; check = Readiness.defaults } in
    ignore (Refine.add_trait db 2 ~principle:"Cites" ~provenance:"seen" evidence);
    db
  in
  let small = lazy (with_trait small) and large = lazy (with_trait large) in
  let same name work =
    is_linear ~limit:4. name
      (fun () -> for _ = 1 to 50 do ignore (work (Lazy.force small)) done)
      (fun () -> for _ = 1 to 50 do ignore (work (Lazy.force large)) done)
  in
  same "prompt" (fun db -> ignore (Publication.render db 2 Publication.plain); "");
  same "count" (fun db -> string_of_int (Shard.count db { Shard.any with soul_id = Some 2 } ~now));
  same "signals" (fun db -> string_of_int (List.length (Evidence.report db 2 Evidence.defaults ~now).signals))

let%test_unit "a line of 900 traces is followed in a moment [budget 5s: 900 successions]" =
  Sample.with_db (fun db ->
      ignore (Sample.soul db "Fox");
      let settlement : Trace_change.settlement = { state = Done; reason = "next"; at = None } in
      let context = Sample.at Sample.start in
      Db.transaction db (fun () ->
          ignore (Trace_change.record db (Sample.trace "first" [ (1, Owner) ]) context);
          for id = 1 to 899 do
            ignore (Trace_change.roll db id settlement (Sample.trace "" []) context)
          done);
      check "whole" (List.length (Trace_report.chain db 450).traces = 900);
      check "fast" (median (fun () -> Trace_report.chain db 1) < 200.))

let%test_unit "text work is linear [budget 5s: a megabyte]" =
  let text count = String.concat " " (List.init count (fun i -> "Müller-" ^ string_of_int i)) in
  let small = text 10_000 and large = text 80_000 in
  List.iter
    (fun (name, work) -> is_linear ~limit:24. name (fun () -> work small) (fun () -> work large))
    [
      ("trigrams", fun text -> ignore (Grams.of_text text));
      ("words", fun text -> ignore (Text.collapse_spaces text));
      ("lowercase", fun text -> ignore (Text.lowercase text));
      ("replace", fun text -> ignore (Text.replace_all text "e" "ee"));
      ("JSON", fun text -> ignore (Json.parse (Json.print (Json.text text))));
      ("CSV", fun text -> ignore (Ether_format.csv_rows (Text.replace_all text " " "\n")));
      ("quoted CSV", fun text -> ignore (Ether_format.csv_rows ("\"" ^ Text.replace_all text " " "\"\"" ^ "\"")));
      ("credentials", fun text -> ignore (Credential.is_in text));
    ]
