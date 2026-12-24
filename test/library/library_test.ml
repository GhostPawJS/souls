(* Every function of the public library, on what it promises. *)

let check = Hunt.Unit.check
let now = 1_780_000_000_000.
let day = 86_400_000.
let at time = Souls.At time
let with_db run = Souls.with_open ":memory:" run

let reviewer db =
  Souls.Soul.create db ~now ~slug:"rev" ~external_id:"x-1" ~name:"Reviewer"
    ~essence:"Reads intent." ~description:"Reviews code" ()

let drop db ?(source = "chat") ?(now = now) soul_id content =
  (Souls.Shard.drop db ~now ~source ~soul_ids:[ soul_id ] content).shard.id

let trait db ?(evidence = []) soul_id principle =
  fst (Souls.Refinement.add_trait db soul_id ~now ~evidence ~principle ~provenance:"Seen often")

let fails expected run =
  match run () with
  | _ -> check "it was refused" false
  | exception error -> check (Printexc.to_string error) (expected error)

let is_error code = function Souls.Error (other, _) -> code = other | _ -> false
let ids = List.map (fun (trace : Souls.Trace.t) -> trace.id)

let%test_unit "the example of the documentation" =
  let printed =
    with_db (fun db ->
        let soul =
          Souls.Soul.create db ~name:"Reviewer" ~essence:"Reads intent before details."
            ~description:"Reviews code" ()
        in
        let { Souls.Shard.shard; _ } =
          Souls.Shard.drop db ~source:"chat" ~soul_ids:[ soul.id ] "Asked why before suggesting how"
        in
        ignore
          (Souls.Refinement.add_trait db soul.id ~evidence:[ shard.id ] ~principle:"Ask why first"
             ~provenance:"Several reviews");
        Souls.Soul.render db soul.id)
  in
  check printed
    (printed
    = "# Reviewer\n*Reviews code*\n\nReads intent before details.\n\n## Traits\n- Ask why first")

let%test_unit "souls are created, found, put to rest and brought back" =
  with_db (fun db ->
      let soul = reviewer db in
      let is_it = function Some (found : Souls.Soul.t) -> found.id = soul.id | None -> false in
      check "by id" (is_it (Souls.Soul.find db soul.id));
      check "by name" (is_it (Souls.Soul.by_name db "Reviewer"));
      check "by reference" (is_it (Souls.Soul.by_external_id db "x-1"));
      check "in words" (List.for_all (fun it -> Souls.Soul.resolve db it = soul.id) [ "rev"; "ext:x-1"; "1" ]);
      fails (is_error Conflict) (fun () -> reviewer db);
      fails (is_error Not_found) (fun () -> Souls.Soul.retire db 99);
      check "attuned" ((Souls.Soul.stamp_attuned db ~now soul.id).last_attuned_at = Some now);
      check "at rest" ((Souls.Soul.retire db ~now soul.id).deleted_at = Some now);
      check "listed apart" (Souls.Soul.list db = [] && List.length (Souls.Soul.dormant db) = 1);
      let back = Souls.Soul.awaken db ~now ~name:"Critic" soul.id in
      check "back" (back.name = "Critic" && back.deleted_at = None))

let%test_unit "a time that Node.js could not read is not stored" =
  with_db (fun db ->
      let late = 1.7e18 and known = (reviewer db).id in
      let is_refused = function Souls.Storage _ | Souls.Error _ | Souls.Refused _ -> true | _ -> false in
      fails is_refused (fun () ->
          ignore (Souls.Soul.create db ~now:late ~name:"Late" ~essence:"E" ~description:"D" ()));
      fails is_refused (fun () -> ignore (Souls.Soul.stamp_attuned db ~now:late known));
      check "only who was known" (List.map (fun (s : Souls.Soul.t) -> s.id) (Souls.Soul.list db) = [ known ]))

let%test_unit "shards back traits, and history keeps what changed" =
  with_db (fun db ->
      let soul = reviewer db in
      let shard = drop db soul.id "Asked why before how" in
      let asking = trait db ~evidence:[ shard ] soul.id "Ask why first" in
      check "cited"
        (match Souls.Shard.find db shard with Some it -> it.trait_ids = [ asking.id ] | None -> false);
      let revised =
        Souls.Refinement.revise_trait db ~now ~reason:"Clearer" ~principle:"Ask why, then how" asking.id
      in
      check "revised" (revised.principle = "Ask why, then how");
      let changed, _ =
        Souls.Refinement.update_soul db ~now ~reason:"Sharper" soul.id
          { Souls.Refinement.nothing with essence = Some "Reads why."; slug = Set None }
      in
      check "updated" (changed.essence = "Reads why." && changed.slug = None && changed.name = "Reviewer");
      let history = Souls.Revision.history db ~soul_id:soul.id () in
      check "all in the history"
        (List.exists (fun (it : Souls.Revision.t) -> it.old_text = Some "Ask why first") history
        && List.exists (fun (it : Souls.Revision.t) -> it.entity = Essence) history);
      check "limited" (List.length (Souls.Revision.history db ~trait_id:asking.id ~limit:1. ()) = 1);
      check "active" (Souls.Trait.count_active db soul.id = 1);
      check "reverted" ((Souls.Trait.revert db ~now asking.id).status = Reverted);
      check "active again" ((fst (Souls.Trait.reactivate db ~now asking.id)).status = Active);
      check "listed"
        (Souls.Trait.list db ~status:Active soul.id = Option.to_list (Souls.Trait.find db asking.id)))

let%test_unit "shards are listed, searched, counted, revealed and withdrawn" =
  with_db (fun db ->
      let soul = reviewer db in
      let first = Souls.Shard.drop db ~now ~occurred_at:(Said "2026-05-01") ~tags:[ "Work" ]
          ~idempotency_key:"k" ~source:"mail" ~soul_ids:[ soul.id ] "Green tea helps" in
      check "times and tags"
        (first.shard.occurred_at = Some 1_777_593_600_000. && first.shard.tags = [ "work" ]);
      let again = Souls.Shard.drop db ~now ~idempotency_key:"k" ~source:"mail" ~soul_ids:[ soul.id ] "Green tea helps" in
      check "once" (again.is_duplicate && again.shard.id = first.shard.id);
      let sealed = Souls.Shard.drop db ~now ~sealed:true ~source:"chat" ~soul_ids:[ soul.id ] "Hidden tea" in
      let other = drop db soul.id "Black coffee" in
      let options = { Souls.Shard.any with soul_id = Some soul.id } in
      check "all" (List.length (Souls.Shard.list db ~now { options with status = Some All }) = 3);
      check "searched"
        (List.map (fun (it : Souls.Shard.t) -> it.id) (Souls.Shard.search db ~now "green") = [ first.shard.id ]);
      check "a page of the search" ((Souls.Shard.search_page db ~now "coffee").total = 1);
      let page = Souls.Shard.page db ~now { options with limit = 1.; status = Some All } in
      check "a page" (List.length page.items = 1 && page.total = 3 && page.has_more);
      check "revealed"
        (List.for_all (fun (it : Souls.Shard.t) -> not it.is_sealed) (Souls.Shard.reveal db ~now [ sealed.shard.id ]));
      check "pending" (Souls.Shard.pending_count db soul.id = 3);
      check "by soul" (Souls.Shard.by_soul db = [ (soul.id, 3) ]);
      check "by source" (List.assoc_opt "mail" (Souls.Shard.by_source db ()) = Some 1);
      check "by tag" (Souls.Shard.by_tag db ~soul_id:soul.id () = [ ("work", 1) ]);
      let gone = Souls.Shard.withdraw db ~now ~reason:"Wrong" ~by:first.shard.id other in
      check "withdrawn" (gone.withdrawn_at = Some now && gone.superseded_by = Some first.shard.id);
      let trait = trait db soul.id "Drink tea" in
      Souls.Shard.cite db ~now first.shard.id ~trait_id:trait.id;
      fails (is_error Validation) (fun () -> Souls.Shard.cite db other ~trait_id:trait.id);
      let input content : Souls.Shard.input =
        { content; source = "s"; soul_ids = [ soul.id ]; tags = []; is_sealed = false;
          occurred_at = None; tz = None; idempotency_key = None; ref_ = None; trace_ids = []; now = Some now }
      in
      check "several" (List.length (fst (Souls.Shard.drop_all db [ input "a"; input "b" ])) = 2);
      let before = List.length (Souls.Shard.list db ~now { options with status = Some All }) in
      fails (is_error Validation) (fun () -> Souls.Shard.drop_all db [ input "c"; input "" ]);
      check "or none" (List.length (Souls.Shard.list db ~now { options with status = Some All }) = before))

let%test_unit "evidence makes a soul ready, and levels can be undone" =
  with_db (fun db ->
      let soul = reviewer db in
      List.iteri
        (fun index source ->
          ignore
            (drop db ~source ~now:(now +. (float_of_int index *. 5. *. day)) soul.id
               "Asks why before suggesting how to change code"))
        [ "chat"; "mail"; "chat"; "call"; "mail"; "chat"; "call"; "mail" ];
      let now = now +. (40. *. day) in
      let options = { Souls.Readiness.defaults with now = Some now } in
      check "checked"
        (match Souls.Readiness.check db ~options soul.id with Some it -> it.is_ready && it.pending = 8 | None -> false);
      check "ready" (List.map fst (Souls.Readiness.ready_souls db ~options ()) = [ soul.id ]);
      let report = Souls.Evidence.report db ~now soul.id in
      check "one cluster" (List.map (fun (it : Souls.Evidence.cluster) -> it.size) report.clusters = [ 8 ]);
      check "in words" (String.length (Souls.Evidence.markdown db ~now soul.id) > 100);
      let profile = Souls.Profile.read db ~readiness:options soul.id in
      check "profile" (profile.is_ready && profile.pending = 8 && profile.traits = []);
      let a = trait db soul.id "Ask why" and b = trait db soul.id "Read twice" in
      let plan : Souls.Level.plan =
        { essence = "Asks why."; promoted = [ a.id ]; carried = [ b.id ]; consolidations = [] }
      in
      let missing = Souls.Level.validate db soul.id { plan with carried = [] } in
      check "forgets a trait" ((not missing.is_valid) && missing.missing = [ b.id ]);
      check "valid" (Souls.Level.validate db soul.id plan).is_valid;
      let level, _ = Souls.Level.up db ~readiness:options soul.id plan in
      check "up" (level.level = 2 && level.promoted = [ a.id ]);
      check "history" (Souls.Level.history db soul.id = [ level ]);
      Souls.Level.revert db ~now soul.id;
      check "undone"
        (match Souls.Soul.find db soul.id with Some it -> it.level = 1 && it.essence = "Reads intent." | None -> false);
      let care = Souls.Maintenance.run db ~readiness:options () in
      check "care" (List.map fst care.ready = [ soul.id ]);
      let review = Souls.Maintenance.review_no_change db ~now ~reason:"Fine" soul.id in
      check "reviewed" (Souls.Maintenance.reviews db soul.id = [ review ]))

let%test_unit "traces are recorded, changed, settled and reported" =
  with_db (fun db ->
      let open Souls.Trace in
      let soul = reviewer db in
      let other = (Souls.Soul.create db ~name:"Fox" ~essence:"E" ~description:"D" ()).id in
      let now = at now in
      let owned text = plain text [ (soul.id, Owner) ] in
      let first =
        record db ~now ~tz:"UTC" { (owned "Send the report") with due_at = Some (Said "+1d"); tags = [ "promise" ] }
      in
      check "open" (first.state = Open && first.due_at <> None);
      let first = revise db ~now first.id
          { text = Some "Send the long report"; due_at = Keep; weight = Set (Some 0.5); supersedes = Keep;
            merged_from = None; reason = "Clearer" } in
      check "revised" (first.text = "Send the long report" && first.weight = Some 0.5 && first.revision = 2);
      let linked = link db ~now first.id ~soul_id:other Counterpart in
      check "linked" (List.length linked.souls = 2);
      check "unlinked" (List.length (unlink db ~now ~reason:"No" first.id ~soul_id:other Counterpart).souls = 1);
      check "tagged" (List.mem "big" (tag db ~now first.id [ "big" ]).tags);
      check "untagged" (not (List.mem "big" (untag db ~now ~reason:"No" first.id [ "big" ]).tags));
      ignore (cite db ~now first.id ~shard_id:(drop db soul.id "Said so"));
      let next = roll db ~now ~text:"Send the next" ~due_at:(at 2e12) first.id { state = Done; reason = "Sent"; at = None } in
      check "rolled" (next.supersedes = Some first.id && next.text = "Send the next" && next.due_at = Some 2e12);
      check "settled"
        (match find db first.id with Some it -> it.state = Done && it.settle_reason = Some "Sent" | None -> false);
      check "chain" (List.length (chain db next.id).traces = 2);
      check "history" (List.length (history db first.id) > 5);
      let more = record_all db ~now [ { (owned "Call back") with due_at = Some now }; owned "Tidy up" ] in
      let options = { any with context = { now = Some now; tz = None } } in
      check "due" (ids (due db options).traces = [ (List.hd more).id ]);
      check "listed" ((list db { options with state = Some Open }).total = 3);
      check "searched" (ids (search db "tidy" options).page.traces = [ (List.nth more 1).id ]);
      ignore (settle db ~now (List.hd more).id { state = Dropped; reason = "No"; at = None });
      check "stats" ((stats db { options with soul_id = Some soul.id }).heads_total >= 1);
      check "changes" ((changed_since db (at (1_780_000_000_000. -. day)) options).page.total >= 3);
      check "compacted" ((compact db ~dry_run:true ()).revisions > 0))

let%test_unit "souls are published between markers and compared" =
  with_db (fun db ->
      let soul = reviewer db in
      let path = Filename.temp_file "souls" ".md" in
      let write text = Out_channel.with_open_bin path (fun out -> output_string out text) in
      let read () = In_channel.with_open_bin path In_channel.input_all in
      Fun.protect ~finally:(fun () -> Sys.remove path) (fun () ->
          write "before\n<!-- souls:begin -->\nold\n<!-- souls:end -->\nafter\n";
          let target = { Souls.Publication.alone with into = Some path } in
          let prepared = Souls.Publication.prepare db soul.id target in
          check "nothing written yet" (prepared.exists && prepared.text <> read ());
          let published = Souls.Publication.publish db soul.id target in
          check "written" (read () = published.rendered.text);
          let text = read () in
          check "the rest is left"
            (String.starts_with ~prefix:"before\n" text && String.ends_with ~suffix:"after\n" text);
          check "the same" (Souls.Publication.compare db soul.id text).is_same;
          check "with commitments"
            (Souls.Publication.render db
               ~options:{ Souls.Publication.plain with commitments = Some Open } soul.id
            = Souls.Soul.render db soul.id)))

let%test_unit "nothing is published to a path with a NUL" =
  with_db (fun db ->
      let soul = reviewer db in
      let folder = Filename.temp_dir "souls-library" "" in
      let target = { Souls.Publication.alone with into = Some (Filename.concat folder "new\000x") } in
      fails (is_error Usage) (fun () -> Souls.Publication.prepare db soul.id target);
      fails (is_error Usage) (fun () -> Souls.Publication.publish db soul.id target);
      check "nothing was made" (Sys.readdir folder = [||]);
      Sys.rmdir folder)

let%test_unit "settings, tools, transactions and errors" =
  with_db (fun db ->
      Souls.Config.set db "strict" "true";
      check "kept" (Souls.Config.get db "strict" = Some "true" && Souls.Config.list db = [ ("strict", "true") ]);
      fails (is_error Validation) (fun () -> Souls.Config.set db "strict" "maybe");
      check "tools" (List.length Souls.Tool.list = 9);
      let input =
        Souls.json_of_string {|{"action":"create","name":"Fox","essence":"E","description":"D"}|}
      in
      let answer = Souls.json_to_string (Souls.Tool.call db "manage_soul" input) in
      check answer (String.starts_with ~prefix:{|{"ok":true|} answer);
      fails (is_error Not_found) (fun () -> Souls.Tool.call db "nothing" input);
      fails (function Souls.Refused _ -> true | _ -> false) (fun () -> Souls.json_of_string "{");
      (try Souls.transaction db (fun () -> ignore (reviewer db); failwith "stop") with Failure _ -> ());
      check "undone" (Souls.Soul.by_name db "Reviewer" = None));
  let closed = Souls.open_ ":memory:" in
  Souls.close closed;
  fails (function Souls.Refused _ -> true | _ -> false) (fun () -> Souls.Soul.list closed)

(* {1 The catalogue, from a server on this machine} *)

let answer ?(status = "200 OK") ?(headers = []) body =
  String.concat "\r\n"
    ((("HTTP/1.1 " ^ status) :: headers)
    @ [ "Content-Length: " ^ string_of_int (String.length body); "Connection: close"; ""; body ])

(** Runs [use] with the address of a server that answers requests, one after the other, with what
    [answers] says: nothing means silence until the caller gives up. Returns the requests as well. *)
let with_server answers use =
  let socket = Unix.socket ~cloexec:true PF_INET SOCK_STREAM 0 in
  Unix.bind socket (ADDR_INET (Unix.inet_addr_loopback, 0));
  Unix.listen socket 8;
  let port = match Unix.getsockname socket with ADDR_INET (_, port) -> port | _ -> assert false in
  let serve answer =
    let client, _ = Unix.accept ~cloexec:true socket in
    let buffer = Bytes.create 8192 in
    let request = Bytes.sub_string buffer 0 (Unix.read client buffer 0 8192) in
    (match answer with
    | Some text -> ignore (Unix.write_substring client text 0 (String.length text))
    | None -> ignore (Unix.read client buffer 0 1));
    Unix.close client;
    request
  in
  let server = Domain.spawn (fun () -> List.map serve answers) in
  let result = use (Printf.sprintf "http://127.0.0.1:%d" port) in
  let requests = Domain.join server in
  Unix.close socket;
  (result, requests)

let source url : Souls.Ether.source =
  { id = "mine"; kind = "github-csv"; url; label = "Mine"; etag = None; last_fetched_at = None; entry_count = 0 }

let with_catalogue url run =
  let db = Souls.Ether.open_ ":memory:" in
  Fun.protect ~finally:(fun () -> Souls.close db) (fun () ->
      Souls.Ether.register db (source url);
      run db)

let refresh ?timeout db = Souls_http.run (Souls.Ether.refresh db ?timeout "mine")

let%test_unit "a catalogue is fetched, searched and left alone when nothing changed" =
  let csv = "act,prompt\nTea master,\"Brew tea, slowly\"\nK\xc3\xb6chin,Cook soup\n" in
  let (), requests =
    with_server
      [
        Some (answer ~status:"302 Found" ~headers:[ "Location: /moved" ] "");
        Some (answer ~headers:[ "ETag: \"v1\"" ] csv);
        Some (answer ~status:"302 Found" ~headers:[ "Location: /moved" ] "");
        Some (answer ~status:"304 Not Modified" "");
      ]
      (fun url ->
        with_catalogue (url ^ "/first") (fun db ->
            let fetched = refresh db in
            check "two entries" (fetched.entries_written = 2 && not fetched.is_skipped);
            check "counted" (Souls.Ether.count db ~source_id:"mine" () = 2);
            (match Souls.Ether.search db "soup" with
            | [ found ] ->
                check found.name (found.name = "K\xc3\xb6chin");
                check "whole" (match Souls.Ether.entry db found.id with Some it -> it.content = "Cook soup" | None -> false)
            | found -> check (string_of_int (List.length found)) false);
            check "nothing new" (refresh db).is_skipped;
            Souls.Ether.remove_source db "mine";
            check "gone" (Souls.Ether.sources db = [] && Souls.Ether.count db () = 0)))
  in
  check "asks for changes only" (String.lowercase_ascii (List.nth requests 3) |> fun it ->
    String.split_on_char '\n' it |> List.exists (fun line -> String.trim line = "if-none-match: \"v1\""));
  check "follows" (String.starts_with ~prefix:"GET /moved " (List.nth requests 1))

let%test_unit "an answer may be announced early and end with trailers" =
  let answer =
    "HTTP/1.1 103 Early Hints\r\nETag: \"early\"\r\n\r\nHTTP/1.1 200 OK\r\nETag: \"real\"\r\nTransfer-Encoding: chunked\r\nTrailer: X-T\r\n\r\n"
    ^ "14\r\nact,prompt\nTea,Brew\n\r\n0\r\nX-T: 1\r\nETag: \"late\"\r\n\r\n"
  in
  ignore
    (with_server [ Some answer ] (fun url ->
         with_catalogue url (fun db ->
             check "one entry" ((refresh db).entries_written = 1);
             check "its own tag" ((List.hd (Souls.Ether.sources db)).etag = Some "\"real\""))))

let%test_unit "a path with a NUL is refused, and no other file is made or read for it" =
  let folder = Filename.temp_dir "souls-library" "" in
  let path = Filename.concat folder "a" in
  let refused = function Souls.Refused _ -> true | _ -> false in
  fails refused (fun () -> Souls.open_ (path ^ "\000b"));
  fails (is_error Usage) (fun () -> Souls.open_ (path ^ "\000b/c"));
  fails refused (fun () -> Souls.Ether.open_ (path ^ "\000b"));
  check "nothing was made" (Sys.readdir folder = [||]);
  Sys.rmdir folder

let%test_unit "a database may be closed twice, also within with_open" =
  Souls.with_open ":memory:" (fun db ->
      Souls.close db;
      Souls.close db;
      fails (function Souls.Refused _ -> true | _ -> false) (fun () -> Souls.Soul.list db))

let%test_unit "what goes wrong on the way is an error, and keeps the entries [budget 1s: waits for a silent server]" =
  let says expected = function
    | Souls.Error (Ether_fetch, message) -> message = expected
    | _ -> false
  in
  let failing ?timeout expected answers =
    ignore (with_server answers (fun url ->
        with_catalogue url (fun db ->
            fails (says (expected url)) (fun () -> refresh ?timeout db);
            check "nothing kept" (Souls.Ether.count db () = 0))))
  in
  failing (fun url -> "HTTP 500 for " ^ url) [ Some (answer ~status:"500 Internal Server Error" "no") ];
  failing (fun _ -> "transfer closed with 91 bytes remaining to read")
    [ Some "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\ntoo short" ];
  failing (fun _ -> "socket hang up") [ Some "HTTP/1.1 200 OK\r\nETag: \"v1\"\r\n" ];
  failing (fun _ -> "Too many redirects (>5).") (List.init 6 (fun _ -> Some (answer ~status:"301 Moved" ~headers:[ "Location: /again" ] "")));
  failing (fun _ -> "Request timed out after 150ms.") ~timeout:150. [ None ];
  with_catalogue "file:///etc/hosts" (fun db -> fails (is_error Ether_fetch) (fun () -> refresh db));
  (* Nobody listens on a port that was just given back. *)
  let url, _ = with_server [] Fun.id in
  with_catalogue url (fun db -> fails (is_error Ether_fetch) (fun () -> refresh db))

let%test_unit "prompts of every kind are found and become souls" =
  let long = String.make 250 'x' in
  let json =
    {|{"prompts":[
        {"agent_name":"Planner","description":" Plans ","full_data":{"System Prompt":"Plan 100% of the \"day\"","Creation Date":"2025"},
         "features":{"is_agent":true,"is_public":true,"is_old":false},"metadata":{"original_filename":"p.json"}},
        {"agent_name":"Wordy","full_data":{"System Prompt":"|}
    ^ long ^ {|"}},
        {"agent_name":"Empty","full_data":{}}, 5]}|}
  in
  let csv = "act,prompt,type,contributor\r\nCook,\"Say \"\"soup\"\"\r\ntwice\",food,ann\r\n,nobody,,\r\n" in
  ignore
    (with_server [ Some (answer json); Some (answer csv); Some (answer "act\nonly") ] (fun url ->
         let db = Souls.Ether.open_ ":memory:" in
         Fun.protect ~finally:(fun () -> Souls.close db) @@ fun () ->
         Souls.Ether.register db { (source (url ^ "/a")) with id = "a"; kind = "github-json" };
         Souls.Ether.register db { (source (url ^ "/b")) with id = "b" };
         let written = List.map (fun (it : Souls.Ether.refreshed) -> it.entries_written) (Souls_http.run (Souls.Ether.refresh_all db ())) in
         check "all but the empty ones" (written = [ 2; 1 ]);
         let one ?source_id ?category query =
           match Souls.Ether.search db ?source_id ?category query with
           | [ found ] -> Option.get (Souls.Ether.entry db found.id)
           | found -> failwith (query ^ ": " ^ string_of_int (List.length found))
         in
         let planner = one ~category:"agent" "Plan" and cook = one ~source_id:"b" "soup" in
         check planner.description (planner.description = "Plans" && planner.external_id = "p.json");
         check "metadata" (Souls.json_to_string planner.metadata = {|{"creationDate":"2025","is_agent":true,"is_public":true}|});
         check cook.content (cook.content = "Say \"soup\"\r\ntwice" && cook.category = Some "food");
         (* This is no search expression, so it is looked for as it stands. *)
         check "as it stands" ((one "\"day").id = planner.id);
         with_db (fun souls ->
             let soul = Souls.Ether.manifest souls ~now ~slug:"plan" planner in
             check soul.essence (soul.name = "Planner" && soul.essence = planner.content && soul.description = "Plans");
             let wordy = Souls.Ether.manifest souls ~now (one "Wordy") in
             check wordy.description (wordy.description = String.sub long 0 200 ^ "...");
             fails (is_error Ether) (fun () -> Souls.Ether.manifest souls ~name:" " planner));
         fails (is_error Ether_parse) (fun () -> Souls_http.run (Souls.Ether.refresh db "b"));
         check "the entries stay" (Souls.Ether.count db ~source_id:"b" () = 1);
         fails (is_error Ether_not_found) (fun () -> Souls.Ether.remove_source db "c");
         Souls.Ether.register_known db;
         check "known sources" (List.length (Souls.Ether.sources db) > 2)))

let%test_unit "whoever waits for a lock lets the holder work [budget 3s: a lock held for a while]" =
  let folder = Filename.temp_dir "souls-library" "" in
  let path = Filename.concat folder "souls.db" in
  Souls.with_open path (fun holder ->
      let soul = reviewer holder in
      let is_held = Atomic.make false in
      let waiting =
        List.map
          (fun write ->
            Domain.spawn (fun () ->
                Souls.with_open path (fun db ->
                    while not (Atomic.get is_held) do Domain.cpu_relax () done;
                    write db)))
          [
            (fun db -> Souls.Config.set db "strict" "true");
            (fun db -> ignore (Souls.Soul.stamp_attuned db ~now soul.id));
            (fun db -> ignore (drop db soul.id "Waited for it"));
          ]
      in
      let start = Unix.gettimeofday () in
      Souls.transaction holder (fun () ->
          ignore (drop holder soul.id "Held it");
          Atomic.set is_held true;
          (* Collecting garbage needs every domain that runs OCaml code. *)
          while Unix.gettimeofday () -. start < 0.2 do
            ignore (Sys.opaque_identity (List.init 1000 string_of_int))
          done);
      check "the holder was not stopped" (Unix.gettimeofday () -. start < 1.5);
      List.iter Domain.join waiting;
      check "all have written"
        (Souls.Config.get holder "strict" = Some "true"
        && Souls.Shard.pending_count holder soul.id = 2
        && (Option.get (Souls.Soul.find holder soul.id)).last_attuned_at = Some now));
  Array.iter (fun name -> Sys.remove (Filename.concat folder name)) (Sys.readdir folder);
  Sys.rmdir folder

exception Timeout

let%test_unit "a signal handler may raise at any time [budget 5s: hundreds of timeouts]" =
  let db = Souls.open_ ":memory:" in
  let soul = reviewer db in
  let shards = List.init 20 (fun n -> drop db soul.id (Printf.sprintf "Tea number %d is hot" n)) in
  let search = Souls.json_of_string {|{"view":"search","query":"water","limit":1}|} in
  let timer after = ignore (Unix.setitimer ITIMER_REAL { it_interval = 0.; it_value = after }) in
  let is_armed = ref false and interrupted = ref 0 in
  let before =
    Sys.signal Sys.sigalrm (Signal_handle (fun _ -> if !is_armed then (is_armed := false; raise Timeout)))
  in
  Fun.protect
    ~finally:(fun () ->
      timer 0.;
      Sys.set_signal Sys.sigalrm before)
    (fun () ->
      for round = 1 to 1500 do
        (try
           is_armed := true;
           timer (0.00001 +. Random.float 0.0002);
           ignore (Souls.Shard.reveal db [ List.nth shards (round mod 20) ]);
           ignore (Souls.Trace.record_all db [ Souls.Trace.plain "Water the tea" [ (soul.id, Owner) ] ]);
           let answer = Souls.json_to_string (Souls.Tool.call db "review_traces" search) in
           check answer (String.starts_with ~prefix:{|{"ok":true|} answer);
           Souls.transaction db (fun () ->
               ignore (Souls.Shard.search db "tea");
               Souls.transaction db (fun () -> ignore (drop db soul.id "Tea and rain")));
           is_armed := false
         with Timeout -> incr interrupted);
        timer 0.;
        (* Whatever was interrupted, the next write finds the connection as it should be. *)
        ignore (Souls.Shard.reveal db shards)
      done);
  check "often enough" (!interrupted > 100);
  Souls.close db

let%test_unit "nothing mistakes a caller's timeout for an answer [budget 20s: thousands of timeouts]" =
  (* Defined in a function, it has no module in its name. *)
  let exception Timeout in
  let db = Souls.open_ ":memory:" in
  let soul = reviewer db in
  for n = 1 to 60 do
    ignore (drop db soul.id (Printf.sprintf "Tea number %d is hot" n));
    ignore (Souls.Trace.record_all db [ Souls.Trace.plain (Printf.sprintf "Water the tea %d" n) [ (soul.id, Owner) ] ])
  done;
  let tool name input =
    let input = Souls.json_of_string input in
    (name, fun () -> ignore (Souls.Tool.call db name input))
  in
  let bad = String.concat "," (List.init 30 (fun n -> Printf.sprintf {|{"text":"Cup %d"}|} n)) in
  let json = "[" ^ String.concat "," (List.init 200 string_of_int) ^ "]" in
  let calls =
    [
      ("search", fun () -> ignore (Souls.Shard.search db "hot tea"));
      ("render", fun () -> ignore (Souls.Publication.render db soul.id));
      ("json", fun () -> ignore (Souls.json_of_string json));
      tool "review_traces" {|{"view":"search","query":"tea"}|};
      tool "search_souls" {|{"query":"tea"}|};
      tool "review_souls" {|{"view":"maintenance"}|};
      tool "trace_soul" ({|{"action":"record_batch","dryRun":true,"items":[|} ^ bad ^ "]}");
    ]
  in
  let is_armed = ref false and raised = ref false in
  let timer after = ignore (Unix.setitimer ITIMER_REAL { it_interval = 0.; it_value = after }) in
  let before =
    Sys.signal Sys.sigalrm
      (Signal_handle
         (fun _ ->
           if !is_armed then (
             is_armed := false;
             raised := true;
             raise Timeout)))
  in
  let swallowed (name, call) =
    let started = Unix.gettimeofday () in
    for _ = 1 to 5 do call () done;
    let once = (Unix.gettimeofday () -. started) /. 5. in
    (* Long enough for the timer to hit. *)
    let times = max 1 (int_of_float (0.001 /. once)) in
    let usual = once *. float_of_int times in
    let missing = ref 0 and interrupted = ref 0 in
    for _ = 1 to 400 do
      raised := false;
      (try
         is_armed := true;
         timer (0.00001 +. Random.float usual);
         for _ = 1 to times do if not !raised then call () done;
         is_armed := false;
         if !raised then incr missing
       with Timeout -> incr interrupted);
      timer 0.
    done;
    check (name ^ " is interrupted often enough") (!interrupted + !missing > 20);
    if !missing > 0 then Some (Printf.sprintf "%s: %d of %d" name !missing (!missing + !interrupted)) else None
  in
  let found =
    Fun.protect
      ~finally:(fun () -> timer 0.; Sys.set_signal Sys.sigalrm before)
      (fun () -> List.filter_map swallowed calls)
  in
  Souls.close db;
  check (String.concat ", " found) (found = [])
