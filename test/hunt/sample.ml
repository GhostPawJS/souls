(** What the suites share: databases in memory, short ways to fill them, and words that meet. *)

open Souls_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let day = Calendar.day_ms
let start = 1_780_000_000_000.
let fresh () = (Opening.open_ Opening.memory).db

let with_db run =
  let db = fresh () in
  Fun.protect ~finally:(fun () -> Db.close db) (fun () -> run db)

let count db sql = Option.get (Db.one db ("SELECT " ^ sql ^ " AS n") [] (fun row -> Db.int row 0))

let soul ?slug ?external_id ?(now = start) db name =
  (Soul.create db { name; essence = "Essence of " ^ name; description = "Someone"; slug; external_id } ~now).id

let shard ?(source = "chat") ?(tags = []) ?(is_sealed = false) ?key ?occurred_at ?(trace_ids = [])
    ?(now = start) ~souls content : Drop.input =
  {
    content;
    source;
    soul_ids = souls;
    tags;
    is_sealed;
    occurred_at = Option.map (fun at -> Moment.At at) occurred_at;
    tz = None;
    idempotency_key = key;
    ref_ = None;
    trace_ids;
    now = Some now;
  }

let trace text souls : Trace_change.input =
  {
    text;
    souls;
    tags = [];
    weight = None;
    created_at = None;
    updated_at = None;
    due_at = None;
    supersedes = None;
    merged_from = [];
    reason = None;
    settlement = None;
    is_import = false;
  }

let at now : Moment.context = { now = Some (At now); tz = None }

(* Texts of few words, alike to every degree; some differ by a letter, some are not ASCII. *)
let vocabulary =
  [| "asks"; "ask"; "why"; "before"; "how"; "reads"; "read"; "twice"; "Müller"; "日本"; "🙂"; "a"; "tests"; "TESTS" |]

let word = Gen.oneof_array vocabulary
let words low high = Gen.(map (String.concat " ") (list_size (int_range low high) word))

(** For tests with files: the path of a database that is gone afterwards. *)
let with_path run =
  let path = Filename.temp_file "souls" ".db" in
  Sys.remove path;
  Fun.protect
    ~finally:(fun () ->
      List.iter (fun suffix -> try Sys.remove (path ^ suffix) with Sys_error _ -> ()) [ ""; "-wal"; "-shm" ])
    (fun () -> run path)

let is_sound db =
  List.iter
    (fun table -> Db.exec db (Printf.sprintf "INSERT INTO %s(%s, rank) VALUES('integrity-check', 1)" table table))
    (List.filter (Schema.has db) [ "shard_fts"; "soul_traces_fts" ]);
  Db.one db "PRAGMA integrity_check" [] (fun row -> Db.text row 0) = Some "ok"
  && Db.one db "PRAGMA foreign_key_check" [] (fun _ -> ()) = None
