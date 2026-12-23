(** The agent skill document, and the cheat sheet. *)

let bin = "ghostpaw-souls"

(* {1 Schemas as tables} *)

type row = { name : string; kind : string; is_required : bool; description : string }

let kind_of (schema : Json_schema.t) =
  match (Json_schema.kind_name schema, schema.one_of) with
  | Some kind, _ -> kind
  | None, [] -> "any"
  | None, branches ->
      let name branch = Option.value (Json_schema.kind_name branch) ~default:"any" in
      Text.concat " / " (List.map name branches)

(** Every field, those of nested objects included. *)
let rec rows ?(prefix = "") (schema : Json_schema.t) =
  Slice.concat_map
    (fun (name, (property : Json_schema.t)) ->
      let branches = if List.is_empty property.one_of then [ property ] else property.one_of in
      let fields (branch : Json_schema.t) =
        let source =
          match branch.items with
          | Some items when List.is_empty branch.properties -> items
          | _ -> branch
        in
        List.map
          (fun (field, _) -> field ^ if List.mem field source.required then " (required)" else "")
          source.properties
      in
      let kind = kind_of property in
      let about =
        match (property.description, Slice.concat_map fields branches) with
        | Some text, _ when not (Text.is_blank text) -> Text.trim text
        | _, [] -> kind ^ " value."
        | _, fields ->
            (if property.items = None then "Object: " else "Array items: ")
            ^ Text.concat ", " fields
      in
      let values =
        if List.is_empty property.enum then ""
        else Text.concat ", " (List.map Json.display property.enum) ^ ". "
      in
      let description =
        Text.replace_all (Text.replace_all (values ^ about) "|" "\\|") "\n" " "
      in
      let nested (branch : Json_schema.t) =
        rows branch ~prefix:(prefix ^ name ^ ".")
        @
        match branch.items with
        | None -> []
        | Some items ->
            let kinds = if List.is_empty items.one_of then [ items ] else items.one_of in
            Slice.concat_map (rows ~prefix:(prefix ^ name ^ "[].")) kinds
      in
      { name = prefix ^ name; kind; is_required = List.mem name schema.required; description }
      :: Slice.concat_map nested branches)
    schema.properties

(* {1 Documents} *)

let example ?action (tool : Tool.t) =
  let input =
    match action with
    | Some action -> Json.record [ ("action", action) ]
    | None -> Json.undefined
  in
  bin ^ " call " ^ tool.name ^ " '" ^ Json.print (Example.input tool.schema ~name:tool.name input) ^ "'"

let quoted text = Json.print (Json.text text)
let install = "curl -fsSL https://raw.githubusercontent.com/GhostPawJS/souls/main/install.sh | sh"
let install_on_windows = "irm https://raw.githubusercontent.com/GhostPawJS/souls/main/install.ps1 | iex"

let describe_tool (tool : Tool.t) =
  let row row =
    "| " ^ row.name ^ " | " ^ row.kind ^ " | "
    ^ (if row.is_required then "yes" else "no")
    ^ " | " ^ row.description ^ " |"
  in
  let actions =
    match List.assoc_opt "action" tool.schema.properties with
    | Some { enum = _ :: _ as actions; _ } -> List.map Option.some (Slice.take 3 actions)
    | _ -> [ None ]
  in
  [
    "## " ^ tool.name;
    "";
    tool.description;
    "";
    "Use when: " ^ tool.when_to_use;
    "";
    "Not for: " ^ tool.when_not_to_use;
    "";
    (if tool.is_read_only then "Read-only." else "Writes: " ^ Tool.side_effects tool ^ ".");
    "";
    "| Parameter | Type | Required | Values / description |";
    "| --- | --- | --- | --- |";
  ]
  @ List.map row (rows tool.schema)
  @ Slice.concat_map (fun action -> [ ""; "```sh"; example ?action tool; "```" ]) actions
  @ [ "" ]

let document () =
  let workflow (guide : Guides.t) = "- `" ^ bin ^ " skill " ^ guide.name ^ "`: " ^ guide.description in
  let principle (trait : Mentor.trait) = "- " ^ trait.principle in
  let package = "@ghostpaw/souls" in
  Text.concat "\n"
    ([
       "---";
       "name: " ^ Manual.name;
       "description: " ^ quoted Manual.description;
       "license: " ^ quoted Manual.license;
       "compatibility: " ^ quoted Manual.compatibility;
       "---";
       "";
       "# " ^ Manual.name;
       "";
       "## Install";
       "";
       "Linux/macOS (checks SHA256SUMS and installs ~/.local/bin/ghostpaw-souls):";
       "";
       "```sh";
       install;
       "```";
       "";
       "Windows x64:";
       "";
       "```powershell";
       install_on_windows;
       "```";
       "";
       "Run tools as `" ^ bin ^ " ...`; use `~/.local/bin/" ^ bin ^ "` if it is not on PATH.";
       "";
       Manual.about;
       "";
       "## Calling tools";
       "";
       "Compact cheat sheet: `" ^ bin ^ " skill --short`. List guides: `" ^ bin ^ " skill --list`.";
       "";
       "MCP: connect to " ^ bin ^ ", then call a tool by name with its JSON arguments.";
       "";
       "CLI: `" ^ bin ^ " call <tool> '<JSON object>'` or `" ^ bin ^ " <tool> --parameter value`.";
       "";
       "Inspect schemas with `" ^ bin ^ " describe <tool>`. Use `--db <path>` to select a database.";
       "";
     ]
    @ Slice.concat_map describe_tool Command.tools
    @ [ "## Workflow guides"; "" ]
    @ List.map workflow Guides.all
    @ [ ""; "## Principles"; "" ]
    @ List.map principle Mentor.traits
    @ [
        "";
        "## Without the binary";
        "";
        "For npm-based environments (Node 24+): `npx -y " ^ package ^ " ...`.";
        "";
        "Harnesses embedding it in code can import `" ^ package ^ "` as a library.";
        "";
      ])

let cheat_sheet () =
  let tool = List.hd Command.tools in
  Text.concat "\n"
    [
      "# " ^ bin ^ " cheat sheet";
      "";
      "Install (Linux/macOS):";
      install;
      "Install (Windows):";
      install_on_windows;
      "";
      "Version: " ^ Version.current;
      bin ^ " --version";
      "";
      "Command help:";
      bin ^ " --help";
      "";
      "List tools:";
      bin ^ " tools";
      "";
      "Inspect parameters:";
      bin ^ " describe " ^ tool.name;
      "";
      "Call a tool with JSON:";
      example tool;
      "";
      "Start the MCP server:";
      bin ^ " mcp";
      "";
      "Full skill and parameter tables:";
      bin ^ " skill";
      "";
      "List workflow guides:";
      bin ^ " skill --list";
      "Read a guide: " ^ bin ^ " skill " ^ (List.hd Guides.all).name;
      "";
      "Compact cheat sheet:";
      bin ^ " skill --short";
      "";
      "Select a database: " ^ bin ^ " --db ./souls.db tools";
      "Use --json for structured output; -q, --quiet suppresses stdout.";
      "";
    ]
