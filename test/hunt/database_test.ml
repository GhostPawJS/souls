(* The native connection, used in ways that would crash C code or stall a program. *)

open Souls_engine

let refused run = match run () with _ -> "" | exception error -> Fault.message error
let names db = Db.all db "SELECT name FROM souls ORDER BY id" [] (fun row -> Db.text row 0)

let%test_unit "a closed connection refuses everything" =
  let db = Sample.fresh () in
  Db.close db;
  let is_closed name run = Hunt.Unit.check name (refused run = "database is not open") in
  is_closed "close" (fun () -> Db.close db);
  is_closed "exec" (fun () -> Db.exec db "SELECT 1");
  is_closed "run" (fun () -> Db.run db "SELECT 1" []);
  is_closed "transaction" (fun () -> Db.transaction db ignore);
  is_closed "list" (fun () -> ignore (Soul.list db))

let%test_unit "a query may run inside itself, and nobody closes the connection meanwhile" =
  Sample.with_db (fun db ->
      let all = [ "Fox"; "Owl"; "Elk" ] in
      List.iter (fun name -> ignore (Sample.soul db name)) all;
      let nested = Db.all db "SELECT name FROM souls ORDER BY id" [] (fun row -> (Db.text row 0, names db)) in
      Hunt.Unit.check "all" (nested = List.map (fun name -> (name, all)) all);
      let message = refused (fun () -> Db.all db "SELECT name FROM souls" [] (fun _ -> Db.close db)) in
      Hunt.Unit.check message (message = "database is in use");
      Hunt.Unit.check "still open" (names db = all))

let%test "integers beyond OCaml's saturate" =
  Sample.with_db (fun db ->
      Sample.count db "9223372036854775807" = max_int && Sample.count db "-9223372036854775807" = min_int)

let%test_unit "a full database keeps nothing of a batch" =
  Sample.with_db (fun db ->
      let soul = Sample.soul db "Fox" in
      let pages = Sample.count db "(SELECT page_count FROM pragma_page_count)" in
      Db.exec db (Printf.sprintf "PRAGMA max_page_count=%d" (pages + 5));
      let inputs = List.init 500 (fun i -> Sample.shard ~souls:[ soul ] (Printf.sprintf "shard number %d" i)) in
      let message = refused (fun () -> Drop.many db inputs Readiness.defaults) in
      Hunt.Unit.check message (Text.contains message "full");
      Hunt.Unit.check "nothing" (Sample.count db "(SELECT COUNT(*) FROM soul_shards)" = 0))

let%test_unit "an integer that Node.js could not read is an error, a real number is not" =
  Sample.with_db (fun db ->
      Db.exec db "CREATE TABLE sizes(whole INTEGER, real REAL)";
      Hunt.Unit.check "not written"
        (refused (fun () -> Db.run db "INSERT INTO sizes(whole) VALUES (?)" [ Db.of_real 1e16 ])
        = "Value is too large to be represented as a JavaScript number: 10000000000000000");
      Db.exec db "INSERT INTO sizes VALUES (1e16, 1e16)";
      let read name = Db.one db ("SELECT " ^ name ^ " FROM sizes") [] (fun row -> Db.real row (Db.col 0 name)) in
      let message = refused (fun () -> read "whole") in
      Hunt.Unit.check message
        (message = "Value is too large to be represented as a JavaScript number: 10000000000000000");
      Hunt.Unit.check "real" (read "real" = Some 1e16))

let%test_unit "after SQLite has ended a transaction, nothing more is stored" =
  Sample.with_db (fun db ->
      (* A full disk, for one, ends all of it at once. The trigger does the same. *)
      Db.exec db
        "CREATE TABLE items(x); CREATE TRIGGER full BEFORE INSERT ON items WHEN NEW.x = 2 BEGIN SELECT \
         RAISE(ROLLBACK, 'disk is full'); END";
      let insert x = Db.run db (Printf.sprintf "INSERT INTO items VALUES (%d)" x) [] in
      let nested x = Db.transaction db (fun () -> insert x) in
      let check name store =
        let store x = ignore (refused (fun () -> store x)) in
        let message = refused (fun () -> Db.transaction db (fun () -> List.iter store [ 1; 2; 3 ])) in
        Hunt.Unit.check (name ^ " refused") (message <> "");
        Hunt.Unit.check name (Sample.count db "(SELECT COUNT(*) FROM items)" = 0)
      in
      check "nested" nested;
      check "alone" insert)

let%test_unit "a damaged search index is an error, not an empty result" =
  Sample.with_db (fun db ->
      let soul = Sample.soul db "Fox" in
      ignore (Drop.one db (Sample.shard ~souls:[ soul ] "tea is hot") Readiness.defaults);
      Db.exec db "UPDATE shard_fts_data SET block = x'0011' WHERE id > 10";
      let message = refused (fun () -> Shard.list ~query:"tea" db Shard.any ~now:Sample.start) in
      Hunt.Unit.check message (Text.contains message "corruption"))

(** A lock held for 0.2 s by a domain that collects garbage, for which it needs all others. [wait]
    gets a connection that waits inside SQLite. *)
let while_locked wait =
  Sample.with_path (fun path ->
      let holder = (Opening.open_ path).db in
      ignore (Sample.soul holder "Fox");
      let is_held = Atomic.make false in
      let waiting =
        Domain.spawn (fun () ->
            let db = Db.open_ path in
            Db.exec db "PRAGMA busy_timeout=5000";
            while not (Atomic.get is_held) do Domain.cpu_relax () done;
            wait db;
            Db.close db)
      in
      let start = Unix.gettimeofday () in
      Db.transaction holder (fun () ->
          ignore (Sample.soul holder "Owl");
          Atomic.set is_held true;
          while Unix.gettimeofday () -. start < 0.2 do
            ignore (Sys.opaque_identity (List.init 1000 string_of_int))
          done);
      let took = Unix.gettimeofday () -. start in
      Domain.join waiting;
      Db.close holder;
      Hunt.Unit.check (Printf.sprintf "the holder took %.1f s" took) (took < 1.5))

let%test_unit "whoever waits inside a statement lets the holder of the lock work [budget 3s: a lock held for a while]" =
  while_locked (fun db -> Db.run db "UPDATE souls SET description = 'waited'" [])

let%test "every domain has its own memory database [budget 3s: 6 times 300 writes]" =
  List.init 6 (fun index ->
      Domain.spawn (fun () ->
          Sample.with_db (fun db ->
              let soul = Sample.soul db (Printf.sprintf "Soul %d" index) in
              for i = 1 to 300 do
                ignore (Drop.one db (Sample.shard ~souls:[ soul ] (Printf.sprintf "shard %d of %d" i index)) Readiness.defaults)
              done;
              Shard.pending_count db soul = 300 && Similar.texts "ask why" "ask why" = 1.)))
  |> List.map Domain.join |> List.for_all Fun.id

let%test_unit "domains share a file without losing a write [budget 10s: 120 commits, each waiting for the disk]" =
  Sample.with_path (fun path ->
      let writes = 12 in
      let soul = let opened = Opening.open_ path in
        Fun.protect ~finally:(fun () -> Db.close opened.db) (fun () -> Sample.soul opened.db "Fox") in
      List.init 5 (fun index ->
          Domain.spawn (fun () ->
              let db = (Opening.open_ ~is_quiet:true path).db in
              for i = 1 to writes do
                let drop ?key text = ignore (Drop.one db (Sample.shard ?key ~souls:[ soul ] text) Readiness.defaults) in
                drop ~key:(string_of_int i) (Printf.sprintf "shared %d" i);
                drop (Printf.sprintf "own %d of %d" i index)
              done;
              Db.close db))
      |> List.iter Domain.join;
      let db = (Opening.open_ path).db in
      Hunt.Unit.check_eq "shared ones once, own ones all" ~expected:(writes + (5 * writes)) ~got:(Shard.pending_count db soul);
      Hunt.Unit.check "sound" (Sample.is_sound db);
      Db.close db)
