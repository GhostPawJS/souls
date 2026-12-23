(** The command line. *)

let bin = Skill.bin

type outcome = Tool_command.outcome = Exit of int | Serve_mcp of string option

(* {1 Commands as arguments} *)

let argument (command : Command.t) name (schema : Json_schema.t) : Args.t =
  let kind_of (schema : Json_schema.t) : Args.kind =
    match schema.types with
    | [ "number" ] -> Number
    | [ "integer" ] -> Integer
    | [ "boolean" ] -> Boolean
    | [ "object" ] -> Json
    | _ -> String
  in
  let item = Option.value schema.items ~default:Json_schema.any in
  let kind, shown =
    match schema.types with
    | [ "array" ] when item.types = [ "object" ] -> (Args.Json_lines, "json")
    | kinds when List.mem "array" kinds -> (List (kind_of item), "array")
    | _ when List.exists (fun (b : Json_schema.t) -> b.types = [ "string" ]) schema.one_of ->
        (String, "string")
    | [] | [ "object" ] -> (Json, "json")
    | kinds -> (kind_of schema, Text.concat "," kinds)
  in
  let is_file =
    match (command.tool.name, Args.camel name) with
    | "manage_soul", "essence" | "observe_soul", "shards" -> true
    | _ -> false
  in
  {
    (Args.make name kind shown ~enum:schema.enum
       ~description:(Option.value schema.description ~default:""))
    with
    is_file;
  }

let positional (command : Command.t) name =
  let schema =
    Option.value (List.assoc_opt name command.tool.schema.properties) ~default:Json_schema.any
  in
  let argument = argument command name schema in
  match (argument.kind, schema.items) with
  | List kind, Some items ->
      let shown = Option.value (Json_schema.kind_name items) ~default:"string" in
      { argument with kind; shown; is_variadic = true }
  | _ -> argument

let flag command required (name, (schema : Json_schema.t)) =
  let argument = argument command (Args.kebab name) schema in
  if List.mem name required then { argument with description = argument.description ^ " (required)" }
  else argument

let global_flags =
  "--busy-timeout <ms> (GHOSTPAW_SOULS_BUSY_TIMEOUT; default 5000), --timings (GHOSTPAW_SOULS_TIMINGS=1), "

let about (command : Command.t) =
  command.tool.description
  ^ (if List.hd command.path = "refinement" then
       "\nrevise <traitId> changes wording; revert <traitId> deactivates the trait and does not restore previous wording."
     else "")
  ^ (if command.path = [ "shard"; "add" ] then
       "\nBatch import: shard add --batch @file (JSON array or JSON Lines); or shard drop-batch --shards @file."
     else "")
  ^ "\nGlobal flags: " ^ global_flags
  ^ "--json, -q, --quiet. Array flags can be repeated or accept a JSON array; commas are literal."

let spec (command : Command.t) : Args.spec =
  let schema = command.tool.schema in
  let is_offered (name, _) = not (List.mem_assoc name command.fixed) in
  {
    command = bin ^ " " ^ Command.path_name command;
    about = about command;
    positionals = List.map (positional command) command.positionals;
    flags =
      List.map (flag command schema.required) (List.filter is_offered schema.properties);
  }

(* {1 Help} *)

let overview matches ~is_complete =
  Text.concat "\n"
    ([ bin ^ " " ^ Version.current; Manual.tagline; ""; "Commands:" ]
    @ List.map (fun command -> "  " ^ Command.path_name command) matches
    @ [
        "  mcp, skill, tools [--json], describe <tool>, call <tool> [JSON|-], completions <bash|zsh|fish>, version";
      ]
    @ (if is_complete then
         [ "Host commands: render, diff, config, report; review <soul> --no-change (see command --help)" ]
       else [])
    @ [
        "Global flags: " ^ global_flags
        ^ "--db <path>, --json, -q, --quiet, --compact, --help/-h, --version/-V/-v, --no-color";
        "Version formats: --version --short, --version --json";
        "";
      ])

let help words =
  match (words, Command.find words) with
  | "trace" :: verb, _ when verb <> [] && verb <> [ "" ] -> (
      match Trace_help.of_verb bin (List.hd verb) with
      | Some text -> text
      | None -> Args.usage ("Unknown trace verb: " ^ List.hd verb))
  | "trace" :: _, _ -> Trace_help.overview bin
  | _, command -> (
      let prefix = Text.concat " " words in
      let is_match command = Text.starts_with (Command.path_name command) prefix in
      match List.filter is_match Command.all with
      | [] -> Args.usage ("Unknown command: " ^ prefix)
      | matches ->
          if command = None then overview matches ~is_complete:(List.is_empty words)
          else Args.help (spec (Command.explained (Option.get command))))

let completions shell =
  let add words word = if List.mem word words then words else word :: words in
  let paths = Slice.concat_map (fun (command : Command.t) -> command.path) Command.all in
  let words =
    Text.concat " "
      (List.rev (List.fold_left add [] paths)
      @ [ "mcp"; "skill"; "tools"; "describe"; "call"; "completions"; "version" ])
  in
  match shell with
  | "bash" :: _ -> "complete -W '" ^ words ^ "' " ^ bin ^ "\n"
  | "zsh" :: _ -> "#compdef " ^ bin ^ "\n_arguments '*:command:(" ^ words ^ ")'\n"
  | "fish" :: _ -> "complete -c " ^ bin ^ " -f -a '" ^ words ^ "'\n"
  | _ -> Args.usage "Expected completion shell: bash, zsh or fish"

(* {1 Input} *)

(** Takes a lone [-] out of the words. *)
let without_dash (spec : Args.spec) words =
  let takes_value token =
    List.exists (fun (flag : Args.t) -> flag.kind <> Boolean && token = "--" ^ flag.name) spec.flags
  in
  (* The number of words that are no flags, whether one is a dash, and all others. *)
  let rec scan count has_dash kept = function
    | "--" :: rest ->
        let has_dash = has_dash || List.mem "-" rest in
        (count + List.length rest, has_dash, List.rev_append kept ("--" :: List.filter (( <> ) "-") rest))
    | flag :: value :: rest when takes_value flag -> scan count has_dash (value :: flag :: kept) rest
    | token :: rest when Text.starts_with token "--" -> scan count has_dash (token :: kept) rest
    | "-" :: rest -> scan (count + 1) true kept rest
    | word :: rest -> scan (count + 1) has_dash (word :: kept) rest
    | [] -> (count, has_dash, List.rev kept)
  in
  match scan 0 false [] words with 1, true, others -> Some others | _ -> None

(** Fields that come as a JSON object from standard input, and the words that remain. *)
let base_input spec words =
  let read () =
    let raw = Host.read_stdin () in
    if Text.is_blank raw then []
    else
      match Args.parse_json raw with
      | None -> Args.usage "Invalid stdin JSON"
      | Some json when Json.is_object json -> Json.fields json
      | Some _ -> Args.usage "Expected stdin JSON object"
  in
  match without_dash spec words with
  | Some words -> (read (), words)
  | None when List.is_empty words && not (Host.stdin_is_tty ()) -> (read (), words)
  | None -> ([], words)

let merge = List.fold_left (fun fields (name, value) -> Json.assign fields name value)

(** Resolves references to souls; what is no text stays for the validation. *)
let resolve db fields =
  let id value = if Json.is_text value then Json.int (Soul.resolve db (Json.to_text value)) else value in
  List.map
    (fun (name, value) ->
      match name with
      | "soulId" -> (name, id value)
      | "soulIds" when Json.is_array value -> (name, Json.list id (Json.items value))
      | _ -> (name, value))
    fields

let check db (command : Command.t) input =
  match Json_schema.validate command.tool.schema input with
  | [] -> ()
  | problems ->
      let advice =
        if List.hd command.path <> "trace" then Json.undefined
        else
          let answer = Tool.to_json (command.tool.run db input) in
          Json.get (Json.get answer "error") "recovery"
      in
      let advice = if Json.is_truthy advice then [ Json.to_text advice ] else [] in
      Args.usage (Text.concat "\n" (problems @ advice))

(* {1 Answers} *)

(** The messages of all warnings, each of them once. *)
let rec warnings found value =
  let add found warning =
    let message = if Json.is_text warning then warning else Json.get warning "message" in
    let text = Json.to_text message in
    if Json.is_text message && not (List.mem text found) then text :: found else found
  in
  if not (Json.is_object value) then found
  else
    List.fold_left
      (fun found (name, child) ->
        match name with
        | "warnings" when Json.is_array child -> List.fold_left add found (Json.items child)
        | "data" | "trait" | "soul" | "result" -> warnings found child
        | _ -> found)
      found (Json.fields value)

let report_warnings (command : Command.t) input value =
  let messages = List.rev_map Text.replace_spaces (warnings [] value) in
  let given name = Json.is_truthy (Json.get input name) in
  let is_essence_note =
    (not (List.is_empty messages))
    && Json.is_true (Json.get value "ok")
    && command.path = [ "soul"; "update" ]
    && (not (Json.is_undefined (Json.get input "essence")))
    && given "operator"
    && List.is_empty (Json.items (Json.get input "shardIds"))
  in
  if is_essence_note then
    Console.complain
      ("note: soul essence updated; no shards were linked (" ^ Text.concat " " messages ^ ")")
  else List.iter (fun message -> Console.complain ("warning: " ^ message)) messages

let report_page value =
  let data = Json.get value "data" in
  let page = if Json.is_truthy data && not (Json.is_array data) then data else value in
  let is_set name = Json.is_truthy (Json.get page name) in
  if is_set "truncated" || is_set "headsTruncated" then
    let total =
      match Json.get page "total" with
      | total when not (Json.is_nullish total) -> total
      | _ -> Json.get page "headsTotal"
    in
    Console.complain
      ("Results truncated (" ^ Json.display total
     ^ " total); use --all or --limit with --offset to continue.")

let exit_code (command : Command.t) (answer : Tool.answer) value =
  let error = Json.get value "error" in
  if Json.get value "outcome" = Json.text "needs_clarification" then 3
  else
    match Json.to_text (Json.get error "code") with
    | "not_found" -> 3
    | "conflict" | "version_mismatch" -> 4
    | "invalid_input"
      when command.tool.name = "manage_soul"
           && Text.contains (Json.to_text (Json.get error "message")) "Soul essence" ->
        2
    | _ -> if answer.is_ok then 0 else 1

(** Scripts find the numbers of a trace at the top, too. *)
let with_ids (command : Command.t) (answer : Tool.answer) value =
  let data = Json.get value "data" in
  if command.tool.name = "trace_soul" && answer.is_ok && Json.is_container data then
    let fields = Json.assign (Json.fields value) "id" (Json.get data "id") in
    Json.record
      (if Json.has data "shardId" then Json.assign fields "shardId" (Json.get data "shardId")
       else fields)
  else value

let execute console argv db (command : Command.t) words =
  let spec = spec command in
  let base, words = base_input spec words in
  let fields = merge (merge base (Args.parse words spec)) command.fixed in
  let fields = Trace_input.prepare command.tool fields in
  Console.notice argv db;
  Opening.use (Opening.resolve db) (fun db ->
      let input = Json.record (resolve db fields) in
      check db command input;
      let answer = command.tool.run db input in
      let value = Tool.to_json answer in
      report_page value;
      report_warnings command input value;
      let code = exit_code command answer value in
      let summary = Json.to_text (Json.get value "summary") in
      (if code <> 0 then
         let message = Json.get (Json.get value "error") "message" in
         Console.complain (if Json.is_text message then Json.to_text message else summary));
      Console.text console
        (if console.is_json || not (Host.stdout_is_tty ()) then
           Console.print console (with_ids command answer value) ^ "\n"
         else
           let data = Json.get value "data" in
           summary ^ "\n"
           ^ Json.print_pretty (if Json.is_nullish data then Json.record [] else data)
           ^ "\n");
      code)

(* {1 Running} *)

type globals = { db : string option; has_help : bool }

(** Takes the global flags out of what stands before a [--]. *)
let rec globals found kept = function
  | "--db" :: rest -> (
      match rest with
      | path :: rest when path <> "" && not (Text.starts_with path "--") ->
          globals { found with db = Some path } kept rest
      | _ -> Args.usage "--db requires a path")
  | token :: rest when Text.starts_with token "--db=" ->
      globals found kept ("--db" :: Args.strip "--db=" token :: rest)
  | ("--json" | "--quiet" | "--compact" | "--no-color") :: rest -> globals found kept rest
  | ("--help" | "-h") :: rest -> globals { found with has_help = true } kept rest
  | ([] | "--" :: _) as rest -> (found, List.rev_append kept rest)
  | token :: rest -> globals found (token :: kept) rest

(** [shard add --batch] is another name of [shard drop-batch --shards]. *)
let rename_batch = function
  | "shard" :: "add" :: rest when List.exists Trace_input.is_batch rest ->
      let rename token =
        if token = "--batch" then "--shards"
        else if Text.starts_with token "--batch=" then "--shards=" ^ Args.strip "--batch=" token
        else token
      in
      "shard" :: "drop-batch" :: List.map rename rest
  | words -> words

let version_text argv =
  let { Host.variant; target } = Host.build () in
  let has flag = List.mem flag argv in
  (if has "--json" then
     Json.print
       (Json.record
          [
            ("name", Json.text "souls");
            ("version", Json.text Version.current);
            ("variant", Json.text variant);
            ("target", Json.text target);
          ])
   else if has "--short" then Version.current
   else
     "souls " ^ Version.current ^ " ("
     ^ (if variant = "binary" then "binary, " ^ target else variant)
     ^ ")")
  ^ "\n"

let command console argv =
  let { db; has_help }, words = globals { db = None; has_help = false } [] argv in
  let print text =
    Console.text console text;
    0
  in
  match rename_batch words with
  | "version" :: _ -> print (version_text [])
  | [] -> print (help [])
  | "help" :: words -> print (help words)
  | words when has_help -> print (help words)
  | "completions" :: shell -> print (completions shell)
  | words -> (
      match Command.find words with
      | Some command ->
          let length = List.length command.path in
          execute console argv db command (List.filteri (fun index _ -> index >= length) words)
      | None -> Args.usage ("Unknown command: " ^ Text.concat " " words))

(** Whether the first word is about a tool rather than a command. *)
let is_about_tool argv =
  let rec first = function
    | "--db" :: _ :: rest -> first rest
    | token :: rest when Text.starts_with token "-" -> first rest
    | token :: _ -> Some token
    | [] -> None
  in
  match first argv with
  | None -> false
  | Some ("tools" | "describe" | "call" | "mcp" | "skill") -> true
  | Some word ->
      List.exists (fun (tool : Tool.t) -> Command.bare tool.name = Command.bare word) Command.tools

let run_command argv =
  let console = Console.of_args argv in
  match command console argv with
  | code -> code
  | exception error ->
      let code = match Fault.code error with Some Usage -> 2 | Some Not_found -> 3 | _ -> 70 in
      Console.failure console (Fault.message error)
        ~code:(if code = 2 then "usage_error" else "internal_error");
      code

(** Takes the settings of the database out of the arguments. *)
let rec settings kept = function
  | ([] | "--" :: _) as rest -> List.rev_append kept rest
  | "--timings" :: rest ->
      Opening.settings.has_timings <- true;
      settings kept rest
  | "--busy-timeout" :: rest ->
      let value, rest = match rest with [] -> ("", []) | value :: rest -> (value, rest) in
      set_patience value;
      settings kept rest
  | token :: rest when Text.starts_with token "--busy-timeout=" ->
      set_patience (List.hd (Text.split_on "=" (Args.strip "--busy-timeout=" token)));
      settings kept rest
  | token :: rest -> settings (token :: kept) rest

and set_patience text =
  let milliseconds = Num.of_text text in
  if Text.is_digits text && Num.is_safe milliseconds then
    Opening.settings.patience <- Some milliseconds
  else Args.usage Opening.wrong_patience

let normalize argv =
  let argv = settings [] argv in
  let argv = Option.value (Trace_input.batch argv) ~default:argv in
  let argv = List.map (fun token -> if token = "-q" then "--quiet" else token) argv in
  if Host.env "GHOSTPAW_OUTPUT" = Some "json" && not (List.mem "--json" argv) then argv @ [ "--json" ]
  else argv

let rec before_separator = function
  | [] | "--" :: _ -> []
  | token :: rest -> token :: before_separator rest

let run argv =
  match normalize argv with
  | exception error ->
      Console.complain (Fault.message error);
      Exit 2
  | argv -> (
      let own = before_separator argv in
      if List.exists (fun flag -> List.mem flag own) [ "--version"; "-V"; "-v" ] then (
        Console.text (Console.of_args argv) (version_text own);
        Exit 0)
      else
        match Host_command.run argv with
        | Some code -> Exit code
        | None -> if is_about_tool argv then Tool_command.run argv else Exit (run_command argv))
