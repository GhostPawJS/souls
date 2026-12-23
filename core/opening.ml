(** How the command line and the MCP server open a database file. *)

let memory = ":memory:"

let default_path () =
  match Host.env "GHOSTPAW_SOULS_DB" with
  | Some path when path <> "" -> path
  | _ -> Host.join (Host.home ()) ".ghostpaw/souls.db"

let resolve = function Some path -> path | None -> default_path ()

(* {1 Settings} *)

let usage message = Fault.raise_ Usage message
let wrong_patience = "busy-timeout must be a non-negative integer in milliseconds"

(** Asked for on the command line, where the environment is the default. *)
type settings = { mutable patience : float option; mutable has_timings : bool }

let settings = { patience = None; has_timings = false }

let patience () =
  match (settings.patience, Host.env "GHOSTPAW_SOULS_BUSY_TIMEOUT") with
  | Some asked, _ -> asked
  | None, None -> 5000.
  | None, Some text ->
      let given = Num.of_text text in
      if Num.is_safe given && given >= 0. then given else usage wrong_patience

let has_timings () = settings.has_timings || Host.env "GHOSTPAW_SOULS_TIMINGS" = Some "1"

let report name since =
  if has_timings () then
    Host.err ("timings " ^ name ^ "=" ^ Num.fixed (Clock.now () -. since) 1 ^ "ms\n")

(* {1 Opening} *)

type t = { db : Db.t; since : float }

let close opened =
  Db.close opened.db;
  report "total" opened.since

(** Closes after an exception, which must not give way to another one. *)
let abandon opened = if Db.is_open opened.db then try close opened with _ -> ()

let create_directory path =
  let directory = Host.dirname path in
  match Host.make_directory directory with
  | None -> ()
  | Some code ->
      let reason =
        match code with
        | "ENOTDIR" | "EEXIST" -> "a path component is not a directory"
        | "EACCES" | "EPERM" -> "permission denied"
        | "EROFS" -> "read-only file system"
        | code -> code
      in
      usage ("Cannot create database directory " ^ directory ^ ": " ^ reason)

(** Creates or upgrades the tables; a file that needs neither may well be read-only. *)
let prepare db =
  let since = Clock.now () in
  if not (Schema.is_current db) then (
    if not (Schema.has db "souls") then Db.patiently db (fun () -> Db.exec db "PRAGMA journal_mode=WAL");
    Db.transaction db (fun () -> Schema.install db));
  report "init" since

let open_ ?(is_quiet = false) path =
  let since = Clock.now () in
  let path = if Text.starts_with path "file:" then Host.path_of_url path else path in
  let timeout = patience () in
  if path <> memory then create_directory path;
  let opened = { db = Db.open_ path; since } in
  let { db; _ } = opened in
  match
    Db.be_patient db { timeout; is_quiet };
    Db.patiently db (fun () -> Db.exec db "SELECT 1 FROM sqlite_master LIMIT 1");
    report "open" since;
    prepare db
  with
  | () -> opened
  | exception error ->
      abandon opened;
      Fault.rethrow error

let use path run =
  let opened = open_ path in
  match run opened.db with
  | value ->
      close opened;
      value
  | exception error ->
      abandon opened;
      Fault.rethrow error
