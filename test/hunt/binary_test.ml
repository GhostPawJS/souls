(* The compiled program, started, interrupted and crowded as users do. *)

open Hunt.System

let cli = "../../bin/main.exe"
let program = Filename.concat (Sys.getcwd ()) cli
let souls ?(db = "souls.db") arguments = (cli :: arguments) @ [ "--db"; db ]
let create ?db name = souls ?db [ "soul"; "create"; "--name"; name; "--essence"; "Asks why."; "--description"; "Reviewer"; "-q" ]

let drop ?db ?key text =
  souls ?db
    ([ "shard"; "drop"; "--content"; text; "--source"; "chat"; "--soul-ids"; "1"; "-q" ]
    @ match key with Some key -> [ "--idempotency-key"; key ] | None -> [])

(** A folder with a soul. *)
let ready ?db sb = ignore (succeed sb (create ?db "Fox"))

let shards sb =
  let open Souls_engine in
  let db = Db.open_ (Filename.concat (dir sb) "souls.db") in
  let ids = Db.all db "SELECT id FROM soul_shards ORDER BY id" [] (fun row -> Db.int row 0) in
  let sound = Sample.is_sound db in
  Db.close db;
  check "the file is sound" sound;
  ids

let ended p code = check (output p) (wait_exit p ~timeout:60. () = Unix.WEXITED code)

let%system "killed in the middle of writes, the file stays whole and every answer was true" =
 fun sb ->
  ready sb;
  let writer = spawn sb ~input:Pipe (souls [ "mcp" ]) in
  let call id method_ params =
    send writer (Printf.sprintf {|{"jsonrpc":"2.0","id":%d,"method":"%s","params":%s}|} id method_ params ^ "\n")
  in
  call 0 "initialize" "{}";
  for i = 1 to 300 do
    call i "tools/call"
      (Printf.sprintf {|{"name":"observe_soul","arguments":{"action":"drop","soulIds":[1],"source":"chat","content":"shard number %d"}}|} i)
  done;
  wait_output writer ~timeout:60. {|"id":60,|};
  signal writer Sys.sigkill;
  ignore (wait_exit writer ~timeout:60. ());
  let lines = String.split_on_char '\n' (output writer) in
  let confirmed = List.length (List.filter (fun line -> contains line {|\"ok\":true|} && String.ends_with ~suffix:"}" line) lines) in
  let kept = List.length (shards sb) in
  check (Printf.sprintf "%d were confirmed, %d are there" confirmed kept) (confirmed >= 59 && kept >= confirmed && kept <= confirmed + 1);
  ignore (succeed sb (drop "afterwards"))

let%system "a crowd of writers and readers on a new file" =
 fun sb ->
  let programs = List.init 24 (fun i -> spawn sb (if i mod 4 = 3 then souls [ "soul"; "list"; "-q" ] else create (Printf.sprintf "Soul %d" i))) in
  List.iter (fun p -> ended p 0) programs;
  let list = succeed sb (souls [ "soul"; "list" ]) in
  List.iter (fun i -> if i mod 4 <> 3 then check list (contains list (Printf.sprintf "Soul %d" i))) (List.init 24 Fun.id)

let%system "the same shard from everyone is one shard" =
 fun sb ->
  ready sb;
  List.iter (fun p -> ended p 0) (List.init 20 (fun _ -> spawn sb (drop ~key:"k" "the same")));
  check "one" (shards sb = [ 1 ])

let%system "what is no database is refused and left alone" =
 fun sb ->
  let text = String.concat "" (List.init 300 (fun _ -> "not a database. ")) in
  write sb "souls.db" text;
  check "read" (contains (refuse sb (souls [ "soul"; "list" ])) "not a database");
  check "write" (contains (refuse sb (create "Fox")) "not a database");
  check "untouched" (read sb "souls.db" = text)

let%system "a reader that goes away does not matter" =
 fun sb ->
  let result = run_cmd sb [ "sh"; "-c"; program ^ " tools --json 2>&1 | head -c 10" ] in
  check result.output (result.status = Unix.WEXITED 0 && String.length result.output = 10)

let%system "a file that may not grow is an error, not the end" =
 fun sb ->
  ready sb;
  let item i = Printf.sprintf {|{"content":"shard number %d","source":"chat","soulIds":[1]}|} i in
  write sb "items.json" ("[" ^ String.concat "," (List.init 5000 item) ^ "]");
  let limited = Printf.sprintf "ulimit -f 300; %s shard drop-batch --shards @items.json --db souls.db" program in
  let result = run_cmd sb [ "sh"; "-c"; limited ] in
  check result.output (result.status <> Unix.WEXITED 0 && contains result.output "disk");
  check "nothing of it is there" (shards sb = [])

let%system "days pass" =
 fun sb ->
  let at day arguments =
    let result = run_cmd sb ~at_time:day arguments in
    check result.output (result.status = Unix.WEXITED 0);
    result.output
  in
  ignore (at "2026-01-01" (create "Fox"));
  ignore (at "2026-01-01" (souls [ "trace"; "record"; "Send the report"; "--soul"; "Fox"; "--due"; "+10d"; "-q" ]));
  let due day = contains (at day (souls [ "trace"; "due" ])) "Send the report" in
  check "not yet" (not (due "2026-01-02"));
  check "soon" (due "2026-01-10");
  check "still" (due "2026-06-01")

let%system "a person in a terminal is not kept waiting for input" =
 fun sb ->
  let p = spawn sb ~input:Terminal (souls [ "shard"; "drop" ]) in
  check "it ends by itself" (match wait_exit p ~timeout:5. () with Unix.WEXITED code -> code > 0 | _ -> false);
  check (output p) (contains (output p) "required")

(** The fastest of some runs, as other programs slow this one down but never speed it up. *)
let fastest run =
  let time () =
    let start = Unix.gettimeofday () in
    ignore (run ());
    (Unix.gettimeofday () -. start) *. 1000.
  in
  List.fold_left min infinity (List.init 15 (fun _ -> time ()))

let%system "it starts at once" =
 fun sb ->
  ready sb;
  let version = fastest (fun () -> succeed sb [ cli; "--version" ]) in
  let list = fastest (fun () -> succeed sb (souls [ "soul"; "list" ])) in
  check (Printf.sprintf "%.1f ms, %.1f ms" version list) (version < 60. && list < 80.)

(** Runs a command whose [what] nobody reads any more; [use] gets the other end of its input. *)
let deaf_run sb what arguments ~use =
  let unread, broken = Unix.pipe ~cloexec:true () and input, feed = Unix.pipe ~cloexec:true () in
  let null = Unix.openfile "/dev/null" [ O_RDWR; O_CLOEXEC ] 0 in
  Unix.close unread;
  let command = Array.of_list (souls ~db:(Filename.concat (dir sb) "souls.db") arguments) in
  let output, errors = match what with `Output -> (broken, null) | `Errors -> (null, broken) in
  let pid = Unix.create_process command.(0) command input output errors in
  List.iter Unix.close [ input; broken; null ];
  use feed;
  let rec wait left =
    match Unix.waitpid [ WNOHANG ] pid with
    | 0, _ when left > 0 -> Unix.sleepf 0.05; wait (left - 1)
    | 0, _ -> Unix.kill pid Sys.sigkill; ignore (Unix.waitpid [] pid); Unix.WSIGNALED Sys.sigkill
    | _, status -> status
    | exception Unix.Unix_error (EINTR, _, _) -> wait left
  in
  let status = wait 1200 in
  Unix.close feed;
  status

let%system "a write is done although nobody reads what is said about it" =
 fun sb ->
  ready sb;
  let text = [ "shard"; "drop"; "--content"; "x"; "--source"; "chat"; "--soul-ids"; "1" ] in
  check "without errors" (deaf_run sb `Errors text ~use:ignore = Unix.WEXITED 0);
  check "without output" (deaf_run sb `Output text ~use:ignore = Unix.WEXITED 0);
  check "there" (List.length (shards sb) = 2)

let%system "a server that nobody listens to ends, although its input goes on" =
 fun sb ->
  ready sb;
  let ask feed =
    let line = {|{"jsonrpc":"2.0","id":1,"method":"tools/list"}|} ^ "\n" in
    ignore (Unix.write_substring feed line 0 (String.length line))
  in
  check "ended" (match deaf_run sb `Output [ "mcp" ] ~use:ask with Unix.WEXITED _ -> true | _ -> false)
