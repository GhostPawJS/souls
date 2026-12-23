(** Help for the [trace] commands, which explains more than their schemas do. *)

let dates =
  "ISO (Z/offset or local datetime: --tz, TZ, host zone), YYYY-MM-DD, DD.MM.YYYY, today, tomorrow, yesterday, +Nd, +Nh, epoch ms"

(** What each verb is for, its flags, and an example. *)
let verbs =
  [
    ( "record", "Record a fact or commitment.",
      "soul tag due weight supersedes created-at updated-at import settled reason at tz batch",
      {|"Reviewed the draft" --soul mentor:owner --tag event --settled done --reason "Delivered comments"|} );
    ( "roll", "Settle and record the next open trace atomically.",
      "next-due as reason at text tz",
      "4 --next-due +7d" );
    ( "compact", "Deduplicate revision text explicitly.",
      "dry-run vacuum",
      "--dry-run" );
    ( "revise", "Revise a trace and preserve its history.",
      "text due weight supersedes reason tz",
      {|4 --due +3d --reason "Date moved"|} );
    ( "settle", "Close an existing trace.",
      "as reason at tz",
      {|4 --as done --reason "Delivered the review"|} );
    ( "link", "Add soul links.",
      "soul reason",
      "4 --soul fox:counterpart" );
    ( "unlink", "Remove soul links, retaining at least one.",
      "soul reason",
      {|4 --soul fox:counterpart --reason "Wrong party"|} );
    ( "tag", "Add category tags.",
      "tag reason",
      "4 --tag promise" );
    ( "untag", "Remove category tags.",
      "tag reason",
      {|4 --tag promise --reason "Wrong category"|} );
    ( "cite", "Cite a trace from a shard.",
      "reason",
      "12 4" );
    ( "list", "List all states, newest updated first.",
      "soul role state tag tag-prefix exclude-tag due-before query limit all offset include-retired include-superseded tz",
      "--soul mentor --tag promise --state open" );
    ( "search", "Search trace text and settlement reasons (default limit 20).",
      "soul role state tag exclude-tag tag-prefix include-superseded limit offset all",
      {|"review draft" --soul mentor|} );
    ( "due", "List open due or overdue traces.",
      "soul role tag tag-prefix exclude-tag within limit all offset include-retired include-superseded tz",
      "--soul mentor --within 3d" );
    ( "show", "Show one trace and its evidence.",
      "",
      "4" );
    ( "history", "Show ordered immutable revisions.",
      "",
      "4" );
    ( "chain", "Show a supersedes chain and certainty.",
      "",
      "4" );
    ( "changed", "Review store changes since a date.",
      "since limit all offset tz",
      "--since yesterday" );
    ( "stats", "Compute overdue, settlement, certainty and decay statistics.",
      "soul with half-life-days tag tag-prefix exclude-tag limit all include-retired tz",
      "--soul mentor --with fox --half-life-days 30" );
  ]

let flags =
  [
    ("soul", "string (repeatable)", "Soul reference; writes accept :owner, :counterpart, :subject or :0, :1, :2.");
    ("tag", "string (repeatable)", "Category tag.");
    ("due", "date (" ^ dates ^ ") or none", "Due time; none clears it.");
    ("due-before", "date (" ^ dates ^ ")", "Latest due time.");
    ("batch", "path|-", "Record JSONL atomically; errors identify the line.");
    ("next-due", "date (" ^ dates ^ ")", "Due date for the next open trace.");
    ("updated-at", "date (" ^ dates ^ ")", "Historical update time with --import.");
    ("import", "boolean", "Preserve historical update time (default created-at).");
    ("dry-run", "boolean", "Report compaction without writing.");
    ("vacuum", "boolean", "Vacuum after explicit compaction.");
    ("all", "boolean", "Return all results.");
    ("exclude-tag", "string (repeatable)", "Exclude traces carrying this category.");
    ("tag-prefix", "string", "Match a literal category prefix.");
    ("created-at", "date (" ^ dates ^ ")", "When the fact happened.");
    ("at", "date (" ^ dates ^ ")", "Settlement time, independent of created-at.");
    ("since", "date (" ^ dates ^ ")", "Exclusive start of the change window.");
    ("weight", "number 0..1 or none", "Certainty or importance; none clears it.");
    ("supersedes", "integer trace id", "Repeat or comma separate ids: primary parent first, then merge parents.");
    ("settled", "done|dropped", "Record and settle atomically, with two revisions.");
    ("as", "done|dropped", "Closing state.");
    ("reason", "string", "Honest outcome or explanation for the change.");
    ("text", "string", "Replacement fact or commitment.");
    ("tz", "string", "IANA time zone for calendar dates and offset-less ISO datetimes (then TZ, then host zone).");
    ("role", "owner|counterpart|subject|0|1|2", "Filter linked role.");
    ("state", "open|done|dropped", "Filter state; omitted includes every state.");
    ("query", "string", "Case insensitive text substring.");
    ("limit", "integer", "Maximum results (default 100; stats heads 20).");
    ("offset", "integer", "Number of results to skip.");
    ("within", "string", "Due window, such as 3d or 12h.");
    ("include-retired", "boolean", "Include retired souls.");
    ("include-superseded", "boolean", "Include chain ancestors.");
    ("with", "string", "Other soul for promise settlement statistics.");
    ("half-life-days", "number", "Positive decay half life (default 30 days).");
    ("db", "path", "Database path.");
    ("json", "boolean", "Print structured output.");
    ("quiet", "boolean", "Suppress stdout.");
    ("compact", "boolean", "Print compact JSON.");
    ("help", "boolean", "Show this help.");
  ]

let overview bin =
  let line (verb, purpose, _, _) = "  " ^ Text.pad_end verb 9 ^ " " ^ purpose in
  bin ^ " trace\n\n" ^ Text.concat "\n" (List.map line verbs) ^ "\n"

let of_verb bin wanted =
  List.find_opt (fun (verb, _, _, _) -> verb = wanted) verbs
  |> Option.map (fun (verb, purpose, names, example) ->
         let names = Text.words (names ^ " db json quiet compact help") in
         let line name =
           let _, kind, description = List.find (fun (flag, _, _) -> flag = name) flags in
           "  --" ^ name ^ " <" ^ kind ^ ">  " ^ description
         in
         bin ^ " trace " ^ verb ^ "\n" ^ purpose ^ "\n\nFlags:\n"
         ^ Text.concat "\n" (List.map line names)
         ^ "\n\nExample: " ^ bin ^ " trace " ^ verb ^ " " ^ example ^ " --json\n")
