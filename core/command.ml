(** The words of the command line, and which tool each stands for.

    The command line knows the tools with a few more fields, which {!Trace_input} translates. *)

type t = {
  tool : Tool.t;
  path : string list;
  fixed : (string * Json.t) list;  (** what the words themselves say *)
  positionals : string list;
}

(* {1 Tools} *)

let extended (tool : Tool.t) properties =
  { tool with schema = Json_schema.extend tool.schema properties }

let numbers_or_text = Json_schema.(one_of [ plain "integer"; plain "string" ])

let observe =
  extended Shard_tools.observe
    Json_schema.
      [ ("traceIds", list_of numbers_or_text ~description:"Trace ids, repeated or comma separated.") ]

let trace =
  extended Trace_tools.write
    Json_schema.
      [
        ( "supersedes",
          list_of ~types:[ "array"; "integer"; "null" ] (one_of [ plain "string"; plain "integer" ]) );
        ( "soul",
          list_of (plain "string")
            ~description:"Linked soul[:owner|counterpart|subject]; repeat for more links." );
        ("tag", list_of (plain "string"));
        ("due", string "Due date or none.");
        ("settled", enum [ "done"; "dropped" ] ~description:"Record an already settled trace.");
        ("weight", one_of [ plain "number"; plain "string"; plain "null" ]);
      ]

let traces =
  extended Trace_tools.review
    Json_schema.
      [
        ("soul", plain "string");
        ("with", plain "string");
        ("excludeTag", list_of (plain "string"));
        ("tag", one_of [ plain "string"; list_of (plain "string") ]);
      ]

let tools =
  List.map
    (fun (tool : Tool.t) ->
      match tool.name with
      | "observe_soul" -> observe
      | "trace_soul" -> trace
      | "review_traces" -> traces
      | _ -> tool)
    Tools.all

(** Names count without their dashes and underlines. *)
let bare name = Text.replace_all (Text.replace_all name "-" "") "_" ""

let find_tool name =
  let normalize name = Text.lowercase (bare name) in
  List.find_opt (fun (tool : Tool.t) -> normalize tool.name = normalize name) tools

(* {1 Commands} *)

(** A tool with the noun, and for each value of [property] a verb with the words that follow it. *)
let family tool noun property verbs =
  List.map
    (fun (value, verb, positionals) ->
      { tool; path = [ noun; verb ]; fixed = [ (property, Json.text value) ]; positionals })
    verbs

let path_name command = Text.concat " " command.path
let single tool path positionals = { tool; path; fixed = []; positionals }
let same name positionals = (name, name, positionals)
let shard_drop path = { tool = observe; path; fixed = [ ("action", Json.text "drop") ]; positionals = [ "content" ] }

let all =
  [
    single Shard_tools.search [ "search" ] [ "query" ];
    single Soul_tools.review [ "review" ] [ "view" ];
    single Soul_tools.inspect [ "soul"; "show" ] [ "soulId" ];
  ]
  @ family observe "shard" "action"
      [
        same "drop" [ "content" ];
        ("drop_batch", "drop-batch", []);
        same "reveal" [ "shardIds" ];
        same "retract" [ "id" ];
        same "supersede" [ "id" ];
        same "show" [ "id" ];
        same "history" [ "id" ];
      ]
  @ family Soul_tools.refine "refinement" "action"
      [
        ("refine_with_evidence", "apply", [ "soulId" ]);
        ("add_trait", "add", [ "soulId" ]);
        ("revise_trait", "revise", [ "traitId" ]);
        ("revert_trait", "revert", [ "traitId" ]);
        ("reactivate_trait", "reactivate", [ "traitId" ]);
        ("cite_shard", "cite", [ "traitId"; "shardId" ]);
        ("stamp_attuned", "attune", [ "soulId" ]);
      ]
  @ family Soul_tools.level_up "level" "action"
      [
        same "validate" [ "soulId" ];
        ("execute", "up", [ "soulId" ]);
        same "revert" [ "soulId" ];
      ]
  @ family Soul_tools.manage "soul" "action"
      [
        same "create" [ "name" ];
        same "update" [ "soulId" ];
        same "retire" [ "soulId" ];
        same "awaken" [ "soulId" ];
        same "config_set" [];
        same "config_get" [];
        same "config_list" [];
      ]
  @ family trace "trace" "action"
      [
        same "record" [ "text" ];
        same "revise" [ "id" ];
        same "settle" [ "id" ];
        same "link" [ "id" ];
        same "unlink" [ "id" ];
        same "tag" [ "id" ];
        same "untag" [ "id" ];
        same "cite" [ "shardId"; "id" ];
        same "roll" [ "id" ];
        same "record_batch" [];
        same "compact" [];
      ]
  @ family traces "trace" "view"
      [
        same "list" [];
        same "search" [ "query" ];
        same "due" [];
        same "show" [ "id" ];
        same "history" [ "id" ];
        same "chain" [ "id" ];
        same "changed" [];
        same "stats" [];
      ]
  @ [
      { (single Soul_tools.review [ "soul"; "list" ] []) with fixed = [ ("view", Json.text "list") ] };
      shard_drop [ "shard"; "add" ];
      shard_drop [ "shard"; "observe" ];
    ]

let find words =
  let rec is_start path words =
    match (path, words) with
    | [], _ -> true
    | part :: path, word :: words -> part = word && is_start path words
    | _ :: _, [] -> false
  in
  List.find_opt (fun command -> is_start command.path words) all

(** The command as its help shows it: reviews have shorter words for some of their fields. *)
let explained command =
  if command.tool.name <> "review_souls" then command
  else
    let schema =
      Json_schema.(
        object_ ~required:[ "view" ]
          [
            ("minSourceDiversity", integer "Minimum source diversity (default 2).");
            ("minSpreadDays", number "Minimum occurrence spread in days (default 1).");
            ( "readiness",
              enum [ "converged"; "legacy" ]
                ~description:
                  "converged (default): ready needs a cluster of minClusterSize shards from two or more sources; legacy: the 0.5.1 gate." );
            ("minClusterSize", integer "Shards a converged cluster needs (default 3).");
            ( "view",
              enum [ "list"; "maintenance"; "readiness" ]
                ~description:
                  "list: all active souls, maintenance: run fade + readiness cycle, readiness: crystallization status only." );
          ])
    in
    { command with tool = { command.tool with schema } }
