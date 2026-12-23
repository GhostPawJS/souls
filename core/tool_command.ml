(** The tools by their own names: [tools], [describe], [call], [skill], [mcp] and
    [<tool> --parameter value]. *)

type outcome = Exit of int | Serve_mcp of string option

let bin = Skill.bin

(** What to print and how to exit when a command cannot do its work. *)
exception Failed of { message : string; exit : int }

let fail ?(exit = 2) message = raise (Failed { message; exit })

(* {1 Descriptions} *)

let summary (tool : Tool.t) = tool.name ^ "  " ^ tool.description

let help () =
  bin ^ " " ^ Version.current ^ "\n" ^ Manual.tagline ^ "\n\nUsage: " ^ bin
  ^ " [--db path] <command>\n\
     Commands: tools [--json], describe <tool>, call <tool> [JSON|-], <tool> --parameter value, mcp, skill\n\
     Options: --help, --version, --compact\n\
     Version formats: --version --short, --version --json\n\n"
  ^ Text.concat "\n" (List.map summary Command.tools)
  ^ "\n"

let definition (tool : Tool.t) =
  Json.record
    [
      ("name", Json.text tool.name);
      ("description", Json.text tool.description);
      ("whenToUse", Json.text tool.when_to_use);
      ("whenNotToUse", Json.text tool.when_not_to_use);
      ("readOnly", Json.boolean tool.is_read_only);
      ("sideEffects", Json.text (Tool.side_effects tool));
      ("inputSchema", tool.schema.json);
    ]

let list_tools ~is_json =
  (if is_json then Json.print_pretty (Json.list definition Command.tools)
   else
     let line (tool : Tool.t) = tool.name ^ "\t" ^ Text.replace_spaces tool.description in
     Text.concat "\n" (List.map line Command.tools))
  ^ "\n"

let describe (tool : Tool.t) =
  let row (row : Skill.row) =
    Text.concat " | " [ row.name; row.kind; Bool.to_string row.is_required; row.description ]
  in
  Text.concat "\n"
    ([
       tool.name;
       tool.description;
       "Use when: " ^ tool.when_to_use;
       "Not for: " ^ tool.when_not_to_use;
       "Read only: " ^ Bool.to_string tool.is_read_only;
       "";
       "Parameter | Type | Required | Description";
     ]
    @ List.map row (Skill.rows tool.schema)
    @ [ ""; Json.print_pretty tool.schema.json; "" ])

let explain_call words =
  let target = List.find_opt (fun word -> not (Text.starts_with word "-")) words in
  let row (row : Skill.row) = row.name ^ " | " ^ row.kind ^ " | " ^ row.description in
  "Usage: " ^ bin ^ " call <tool> [JSON|-]\n"
  ^ (match (target, Option.bind target Command.find_tool) with
    | _, Some tool ->
        tool.name ^ "\n"
        ^ Text.concat "\n" (List.map row (Skill.rows tool.schema))
        ^ "\nExample: " ^ Skill.example tool
    | Some name, None when name <> "" -> fail ("Unknown tool: " ^ name)
    | _ -> Text.concat "\n" (List.map summary Command.tools))
  ^ "\n"

let skill words =
  match words with
  | [] | [ "" ] -> Skill.document ()
  | [ ("--help" | "-h") ] ->
      "Usage:\n  " ^ bin ^ " skill\n  " ^ bin ^ " skill --short  Compact cheat sheet\n  " ^ bin
      ^ " skill --list\n  " ^ bin ^ " skill <guide>\n"
  | [ "--short" ] -> Skill.cheat_sheet ()
  | [ "--list" ] ->
      let line (guide : Guides.t) = guide.name ^ "  " ^ Text.replace_spaces guide.description in
      Text.concat "\n" (List.map line Guides.all) ^ "\n"
  | [ name ] -> (
      match Guides.find name with
      | Some guide -> guide.content
      | None -> fail ~exit:1 ("unknown guide " ^ name ^ "; run " ^ bin ^ " skill --list"))
  | _ -> fail "Expected one guide name"

(* {1 Input} *)

(** The value that a word stands for in a field with this schema. *)
let rec coerce (schema : Json_schema.t) word =
  match schema.types with
  | [ ("number" | "integer") ] -> Json.number (Num.of_text word)
  | [ "boolean" ] -> (
      match word with
      | "true" -> Json.boolean true
      | "false" -> Json.boolean false
      | _ -> Fault.other "Expected true or false")
  | [ ("object" | "array") ] -> Json.parse word
  | _ ->
      let attempt branch =
        match coerce branch word with
        | value when List.is_empty (Json_schema.validate branch value) -> Some value
        | _ -> None
        | exception error when Fault.is_own error -> None
      in
      Option.value (List.find_map attempt schema.one_of) ~default:(Json.text word)

let rec parameters (tool : Tool.t) values = function
  | [] -> Json.record values
  | flag :: rest when Text.starts_with flag "--" ->
      let name, inline = Args.split_flag (Args.strip "--" flag) in
      let normalize name = Text.lowercase (Command.bare name) in
      let key, schema =
        match
          List.find_opt (fun (key, _) -> normalize key = normalize name) tool.schema.properties
        with
        | Some property -> property
        | None -> fail ("Unknown parameter: " ^ name)
      in
      let word, rest =
        match (inline, rest) with
        | Some word, _ -> (word, rest)
        | None, ([] | "" :: _) when schema.types = [ "boolean" ] -> ("true", rest)
        | None, next :: _ when schema.types = [ "boolean" ] && Text.starts_with next "--" ->
            ("true", rest)
        | None, word :: rest -> (word, rest)
        | None, [] -> fail ("Missing value: " ^ name)
      in
      let value =
        if schema.types = [ "array" ] && not (Text.starts_with word "[") then
          let items = Option.value schema.items ~default:Json_schema.any in
          let given = Json.items (Json.get (Json.record values) key) in
          Json.list Fun.id (given @ [ coerce items word ])
        else coerce schema word
      in
      parameters tool (Json.assign values key value) rest
  | word :: _ -> fail ("Expected parameter flag: " ^ word)

let json_argument = function
  | _ :: _ :: _ -> fail "Expected a single JSON argument"
  | [ "-" ] -> Json.parse (Host.read_stdin ())
  | [ raw ] -> Json.parse raw
  | [] -> if Host.stdin_is_tty () then Json.record [] else Json.parse (Host.read_stdin ())

(* {1 Calls} *)

let print_answer console (tool : Tool.t) input (answer : Tool.answer) =
  let value = Tool.to_json answer in
  let data = Json.get value "data" in
  let page = if Json.is_truthy data && not (Json.is_array data) then data else value in
  if Json.is_truthy (Json.get page "truncated") || Json.is_truthy (Json.get page "headsTruncated")
  then Console.complain "Results truncated; use --all or --limit with --offset to continue.";
  let is_batch =
    tool.name = "trace_soul" && Json.get input "action" = Json.text "record_batch" && answer.is_ok
  in
  Console.text console
    (if not is_batch then Console.print console value ^ "\n"
     else if console.is_json || not (Host.stdout_is_tty ()) then Json.print data ^ "\n"
     else "Recorded " ^ Num.show (List.length (Json.items data)) ^ " traces.\n");
  if Json.get value "outcome" = Json.text "needs_clarification" then 3
  else if answer.is_ok then 0
  else 1

let call console argv db (tool : Tool.t) read_input =
  let input =
    match read_input () with
    | input -> input
    | exception (Failed _ as failed) -> raise failed
    | exception error -> fail ~exit:1 ("Invalid input: " ^ Fault.message error)
  in
  (match Json_schema.validate tool.schema input with
  | [] -> ()
  | problems ->
      fail ~exit:1
        (Text.concat "\n" problems ^ "; pass "
        ^ Json.print (Example.input tool.schema ~name:tool.name input)));
  Console.notice argv db;
  match
    Opening.use (Opening.resolve db) (fun db ->
        print_answer console tool input (tool.run db input))
  with
  | code -> code
  | exception error -> (
      match Fault.code error with
      | Some Usage -> fail (Fault.message error)
      | _ -> fail ~exit:1 (Fault.describe error))

(* {1 Running} *)

let rec options db kept = function
  | "--db" :: path :: rest when path <> "" && not (Text.starts_with path "--") ->
      options (Some path) kept rest
  | "--db" :: _ -> fail "--db requires a path"
  | "--compact" :: rest -> options db kept rest
  | token :: rest -> options db (token :: kept) rest
  | [] -> (db, List.rev kept)

let find name =
  match Command.find_tool name with Some tool -> tool | None -> fail ("Unknown tool: " ^ name)

let execute console argv words =
  let print text =
    Console.text console text;
    Exit 0
  in
  let db, words = options None [] words in
  match words with
  | [] | ("help" | "--help" | "-h") :: _ -> print (help ())
  | "tools" :: rest -> print (list_tools ~is_json:(List.mem "--json" rest))
  | "skill" :: rest -> print (skill rest)
  | "mcp" :: _ ->
      Console.notice argv db;
      Serve_mcp db
  | "call" :: rest when List.mem "--help" rest || List.mem "-h" rest -> print (explain_call rest)
  | [ ("call" | "describe") ] -> fail "Unknown tool: "
  | "describe" :: name :: _ -> print (describe (find name))
  | "call" :: name :: rest ->
      let tool = find name in
      Exit (call console argv db tool (fun () -> json_argument rest))
  | name :: rest ->
      let tool = find name in
      Exit (call console argv db tool (fun () -> parameters tool [] rest))

let run argv =
  let is_json = List.mem "--json" argv && not (List.mem "tools" argv) in
  let console = { (Console.of_args argv) with is_json } in
  let is_kept token =
    not (token = "--quiet" || token = "--no-color" || (is_json && token = "--json"))
  in
  match execute console argv (List.filter is_kept argv) with
  | outcome -> outcome
  | exception Failed { message; exit } ->
      Console.failure console ~code:"cli_error" message;
      Exit exit
