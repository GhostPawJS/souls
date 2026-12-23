(** Commands for scripts around an agent, which read and write prompt files and settings. *)

let help =
  "render <soul> [--budget chars] [--provenance|--no-provenance] [--order citations|density] [--into file] [--marker souls] [--expect-hash sha256|none]\n\
   diff <soul> --against file|- [--marker souls] (exit 0 same, 1 different; without the requested marker block, compare the whole input minus one trailing newline)\n\
   review <soul> [--no-change] [--reason text]\n\
   config set strict true|false | config get [key] | config list\n\
   report --expect-ids @file|@- (exit 0 matching, 1 different)\n\
   Use --json for structured output. Soul references accept IDs, ext:<id>, slugs, and names (in that order). -q, --quiet suppresses stdout.\n"

let flags =
  let flag ?enum name kind = Args.make ?enum name kind "" in
  let one_of values = List.map Json.text values in
  [
    flag "json" Boolean;
    flag "quiet" Boolean;
    flag "marker" String;
    flag "budget" Integer;
    flag "provenance" Boolean;
    flag "order" String ~enum:(one_of [ "citations"; "density" ]);
    flag "traces" String ~enum:(one_of [ "open"; "due" ]);
    flag "into" String;
    flag "expect-hash" String;
    flag "against" String;
    flag "no-change" Boolean;
    flag "reason" String;
    flag "expect-ids" String;
    flag "record-review" Boolean;
  ]

(** [--no-change] says what the review found; it is not the opposite of a flag [--change]. *)
let parse words ~positionals =
  let words = List.map (fun word -> if word = "--no-change" then "--record-review" else word) words in
  Json.record (Args.parse words { command = ""; about = ""; flags; positionals })

(** Prints a value as JSON or as a text. *)
let write (console : Console.t) value text =
  Console.text console (if console.is_json then Json.print value ^ "\n" else text)

(* {1 Commands} *)

let config console db words =
  let key, value =
    match words with
    | [ "set"; key; value ] ->
        Config.set db key value;
        (key, Config.get db key)
    | "set" :: _ -> Fault.other "Expected config set strict true|false."
    | [ "get" ] | [ "list" ] -> ("", None)
    | [ "get"; key ] -> (key, Config.get db key)
    | _ -> Fault.other "Expected config set|get|list."
  in
  (if key <> "" && key <> "strict" then
    let value = Option.value value ~default:"" in
    write console (Json.record [ (key, Json.text value) ]) (key ^ ": " ^ value ^ "\n")
  else
    let strict = Config.resolve_strict db None and source = Config.strict_source db in
    write console
      (Json.record [ ("strict", Json.boolean strict); ("source", Json.text source) ])
      ("strict: " ^ Bool.to_string strict ^ " (" ^ source ^ ")\n"));
  0

let report console db words =
  let input = parse words ~positionals:[] in
  let file = Input.the_text "expectIds" input in
  if not (Text.starts_with file "@") then Fault.other "Expected --expect-ids @file or @-.";
  let raw = Args.read_file (Args.strip "@" file) in
  let expected = List.filter (( <> ) "") (List.map Text.trim (Text.lines raw)) in
  let actual = Soul.external_ids db in
  let beyond known ids =
    let seen = Tbl.create () in
    List.iter (fun id -> Tbl.set seen id ()) known;
    List.sort_uniq Text.order (List.filter (fun id -> not (Tbl.mem seen id)) ids)
  in
  let missing = beyond actual expected and extra = beyond expected actual in
  write console
    (Json.record [ ("missing", Codec.texts missing); ("extra", Codec.texts extra) ])
    ("missing: " ^ Text.concat ", " missing ^ "\nextra: " ^ Text.concat ", " extra ^ "\n");
  if List.is_empty missing && List.is_empty extra then 0 else 1

(** Revisions and reviews, the latest first; of the same moment, reviews and then higher numbers. *)
let review console db soul_id input =
  let is_new = Input.is_set "recordReview" input in
  if is_new then
    ignore
      (Maintenance.review_no_change db soul_id ?reason:(Input.text "reason" input) ~now:(Clock.now ()));
  let history = Revision.history db ~soul_id and reviews = Maintenance.reviews db soul_id in
  let or_nothing = Option.value ~default:"" in
  let of_revision (r : Revision.t) =
    let by =
      match r.operator with Some name when name <> "" -> " (" ^ name ^ ")" | _ -> ""
    in
    ( (r.created_at, 0, r.id),
      "#" ^ Num.show r.id ^ " " ^ Revision.entity_name r.entity ^ " " ^ or_nothing r.reason ^ by ^ "\n" )
  in
  let of_review (r : Maintenance.review) =
    ( (r.created_at, 1, r.id),
      "#" ^ Num.show r.id ^ " review no change: " ^ or_nothing r.reason ^ "\n" )
  in
  let rows = List.map of_revision history @ List.map of_review reviews in
  let latest_first (a, _) (b, _) = compare (b : float * int * int) a in
  let lines = List.map snd (List.stable_sort latest_first rows) in
  write console
    (Json.record
       [ ("history", Codec.revisions history); ("reviews", Json.list Codec.review reviews) ])
    ((if is_new then "reviewed\n" else "") ^ Text.concat "" lines);
  0

let diff console db soul_id input =
  let against = Input.the_text "against" input in
  if against = "" then Fault.other "--against is required.";
  let marker = Option.value (Input.text "marker" input) ~default:"souls" in
  let difference =
    if against = "-" then Publication.compare db soul_id (Host.read_stdin ()) ~marker
    else Publication.compare_file db soul_id against ~marker
  in
  write console
    (Json.record
       [
         ("same", Json.boolean difference.is_same);
         ("added", Codec.texts difference.added);
         ("removed", Codec.texts difference.removed);
         ("markerFound", Json.boolean difference.has_markers);
       ])
    (if List.is_empty difference.lines then ""
     else "--- " ^ against ^ "\n+++ current\n" ^ Text.concat "\n" difference.lines ^ "\n");
  if difference.is_same then 0 else 1

let render console db soul_id input =
  let options =
    { (Input.prompt input) with include_provenance = Input.is_set "provenance" input }
  in
  let target = Input.target input in
  let into = Input.the_text "into" input in
  let rendered, hash =
    if into = "" then (Publication.prepare db soul_id options { target with into = None }, None)
    else
      let published = Publication.publish db soul_id options target in
      (published.rendered, Some published.file_hash)
  in
  let left_out = rendered.left_out and is_cut = rendered.cut_off <> 0. in
  if is_cut || not (List.is_empty left_out) then
    Console.complain
      ("trimmed: "
      ^ Num.show (List.length left_out)
      ^ " traits (ids "
      ^ Text.concat ", " (List.map Num.show left_out)
      ^ ")"
      ^ if is_cut then ", essence shortened" else "");
  write console
    (Json.record
       ([ ("text", Json.text rendered.text); ("trimmed", Codec.trimmed rendered) ]
       @ Codec.optional "fileHash" Json.text hash))
    (match hash with
    | Some hash -> "wrote " ^ into ^ " sha256:" ^ hash ^ "\n"
    | None -> rendered.text);
  0

let execute console db command words =
  match command with
  | "config" -> config console db words
  | "report" -> report console db words
  | _ ->
      let soul = Args.make "soul" String "" ~is_required:true in
      let input = parse words ~positionals:[ soul ] in
      let soul_id = Soul.resolve db (Input.the_text "soul" input) in
      (match command with "review" -> review | "diff" -> diff | _ -> render)
        console db soul_id input

(* {1 Running} *)

let rec take_db db kept = function
  | "--db" :: path :: rest -> take_db (Some path) kept rest
  | [ "--db" ] -> take_db None kept []
  | token :: rest when Text.starts_with token "--db=" -> take_db (Some (Args.strip "--db=" token)) kept rest
  | token :: rest -> take_db db (token :: kept) rest
  | [] -> (db, List.rev kept)

let is_ours = function
  | ("render" | "diff" | "config" | "report") :: _ -> true
  | "review" :: soul :: _ ->
      not (soul = "" || Text.starts_with soul "-" || List.mem soul [ "list"; "maintenance"; "readiness" ])
  | _ -> false

(** The exit code, or [None] for a command of another kind. *)
let run argv =
  let console = Console.of_args argv in
  let is_global token = List.mem token [ "--json"; "--quiet"; "--no-color"; "--compact" ] in
  let db, words = take_db None [] (List.filter (fun token -> not (is_global token)) argv) in
  if not (is_ours words) then None
  else if List.mem "--help" words || List.mem "-h" words then (
    Console.text console help;
    Some 0)
  else (
    Console.notice argv db;
    match
      Opening.use (Opening.resolve db) (fun db -> execute console db (List.hd words) (List.tl words))
    with
    | code -> Some code
    | exception error ->
        Console.complain (Fault.message error);
        Some (match Fault.code error with Some Usage -> 2 | Some Conflict -> 4 | _ -> 1))
