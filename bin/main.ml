(* The standalone ghostpaw-souls executable. *)

let () =
  (* A reader that has gone away, or a file at its size limit, is an error to report, not a reason
     to die in the middle: the work may matter even when nobody listens. *)
  Sys.set_signal Sys.sigpipe Signal_ignore;
  Sys.set_signal Sys.sigxfsz Signal_ignore;
  if Souls_engine.Zone.is_missing () then
    Souls_engine.Host.err "TZ is ignored and times are in UTC: this system has no time zones (package tzdata).\n";
  let code =
    match Souls_engine.Cli.run (Souls_engine.Host.argv ()) with
    | Exit code -> code
    | Serve_mcp path ->
        Souls_engine.Stdio.serve path;
        0
  in
  exit (Souls_engine.Host.finish code)
