(* The native side of parity/speed.mjs: runs one named operation per line of input, [name number],
   on the database its argument names, and answers with its CPU and wall time in milliseconds. *)
open Souls_engine

let shard ?(soul = 1) content : Drop.input =
  {
    content;
    source = "chat";
    soul_ids = [ soul ];
    tags = [];
    is_sealed = false;
    occurred_at = None;
    tz = None;
    idempotency_key = None;
    ref_ = None;
    trace_ids = [];
    now = None;
  }

let trace text : Trace_change.input =
  {
    text;
    souls = [ (2, Owner) ];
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

let request =
  {|{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"search_souls","arguments":{"query":"jasmine"},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}|}

let operations path db =
  let now = Clock.now in
  let context : Moment.context = { now = None; tz = None } in
  let evidence : Refine.evidence =
    { shard_ids = []; operator = None; reason = None; strict = None; check = Readiness.defaults }
  in
  let tool name fields _ =
    ignore (Tool.to_json ((Option.get (Tools.find name)).run db (Json.record fields)))
  in
  let search ?(options = Shard.any) query on = ignore (Shard.list ~query on options ~now:(now ())) in
  let report on =
    let options = Evidence.defaults in
    ignore (Evidence.markdown (Evidence.report on 3 options ~now:(now ())) options)
  in
  let first_page = { Shard.any with limit = 20. } in
  let traces = { Trace_list.any with limit = Some 20. } in
  let other = Db.open_ path in
  Db.exec other "PRAGMA synchronous=OFF";
  let calls count act _ =
    let fresh = Db.open_ path in
    for _ = 1 to count do act fresh done;
    Db.close fresh
  in
  let elsewhere act i =
    Db.run other "UPDATE soul_shards SET content = ? WHERE id = 9"
      [ Db.of_text (Printf.sprintf "Elsewhere %d" i) ];
    act db
  in
  let size = lazy (Shard.count_of db "SELECT COUNT(*) AS count FROM soul_shards" []) in
  let middle = Lazy.force size / 2 in
  let server = Mcp.souls () in
  [
    ( "write.dropShard",
      fun i ->
        let content = Printf.sprintf "Reviewer documents release planning for project %d" i in
        ignore (Drop.one db { (shard content) with source = "manual_review" } Readiness.defaults) );
    ("read.searchShards", fun _ -> search "jasmine" db);
    ("search_souls", tool "search_souls" [ ("query", Json.text "jasmine") ]);
    ("inspect_souls_item", tool "inspect_souls_item" [ ("soulId", Json.int 1) ]);
    ("review_souls", tool "review_souls" [ ("view", Json.text "list") ]);
    ( "MCP tools/call",
      fun _ ->
        match Mcp.handle server (Json.parse request) with
        | Call { tool; input; finish; _ } ->
            let result = (Option.get (Tools.find tool)).run db input in
            ignore (Json.print (finish (Tool.to_json result) ~is_error:false))
        | _ -> failwith "the request was not understood" );
    ("search, no match", fun _ -> search "zebra quantum" db);
    ("search, first page", fun _ -> ignore (Shard.page ~query:"tea" db first_page ~now:(now ())));
    ("listShards, first page", fun _ -> ignore (Shard.page db first_page ~now:(now ())));
    ("pendingShardCount", fun _ -> ignore (Shard.pending_count db 3));
    ("shardCountsPerSoul", fun _ -> ignore (Shard.by_soul db));
    ("shardCountsByTag", fun _ -> ignore (Shard.by_tag db));
    ("listSouls", fun _ -> ignore (Soul.list db));
    ("getSoulProfile", fun _ -> ignore (Profile.read db 3 Readiness.defaults));
    ("renderSoul", fun _ -> ignore (Publication.render db 3 Publication.plain));
    ("formatEvidence", fun _ -> report db);
    ("crystallizationReadiness", fun _ -> ignore (Readiness.ready_souls db Readiness.defaults));
    ("getTrace", fun _ -> ignore (Trace.get db 7));
    ("listTraces, first page", fun _ -> ignore (Trace_list.list db traces));
    ("searchTraces, first page", fun _ -> ignore (Trace_list.search db "solar" traces));
    ("dueTraces", fun _ -> ignore (Trace_list.due db Trace_list.any));
    ("traceStats", fun _ -> ignore (Trace_report.stats db Trace_list.any));
    ("new connection, 1 search", calls 1 (search "jasmine tea"));
    ("new connection, 2 searches", calls 2 (search "jasmine tea"));
    ("new connection, 5 searches", calls 5 (search "jasmine tea"));
    ("new connection, 1 evidence", calls 1 report);
    ("new connection, 2 evidence", calls 2 report);
    ("foreign write, 1 search", elsewhere (search "jasmine tea"));
    ("foreign write, 1 evidence", elsewhere report);
    ("revealShards", fun i -> ignore (Shard.reveal db [ middle + i ] ~now:(now ())));
    ( "addTrait",
      fun i ->
        let trait, _ =
          Refine.add_trait db 5 ~principle:(Printf.sprintf "Holds %d apart" i) ~provenance:"seen" evidence
        in
        ignore (Trait.revert db trait.id ~now:(now ())) );
    ("citeShard", fun i -> Shard.cite db (100 + i) ~trait_id:1 ~now:(now ()));
    ("recordTrace", fun i -> ignore (Trace_change.record db (trace (Printf.sprintf "Call %d" i)) context));
    ( "recordTraceBatch, 200",
      fun i ->
        let batch = List.init 200 (fun k () -> (trace (Printf.sprintf "Batch %d item %d" i k), context)) in
        ignore (Trace_change.record_all db batch) );
    ( "reviseTrace",
      fun i ->
        ignore
          (Trace_change.revise db 11
             {
               text = Some (Printf.sprintf "Revised %d" i);
               due_at = Keep;
               weight = Keep;
               supersedes = Keep;
               merged_from = None;
               reason = "moved";
             }
             context) );
    ("fadeExhaustedShards", fun _ -> ignore (Shard.fade_exhausted db ~now:(now ())));
    ( "dropShards, 100",
      fun i ->
        let batch = List.init 100 (fun k -> shard ~soul:4 (Printf.sprintf "Batch %d holds item %d for Aya" i k)) in
        ignore (Drop.many db batch Readiness.defaults) );
    ("initSoulsTables", fun _ -> if not (Schema.is_current db) then Schema.install db);
  ]

let () =
  let db = Db.open_ Sys.argv.(1) in
  (* Not waiting for the disk leaves its moods out. *)
  Db.exec db "PRAGMA journal_mode=WAL; PRAGMA synchronous=OFF";
  let operations = operations Sys.argv.(1) db in
  try
    while true do
      let line = input_line stdin in
      let at = String.rindex line ' ' in
      let run = List.assoc (String.sub line 0 at) operations in
      let number = int_of_string (String.sub line (at + 1) (String.length line - at - 1)) in
      let cpu = Sys.time () and wall = Unix.gettimeofday () in
      run number;
      let wall = Unix.gettimeofday () -. wall in
      Printf.printf "%f %f\n%!" ((Sys.time () -. cpu) *. 1000.) (wall *. 1000.)
    done
  with End_of_file -> Db.close db
