(** The [tools] namespace of the npm package. *)

let text = Json.text
let field = Json.get

(* {1 Definitions} *)

type handler = Db.t -> Json.t -> Json.t

external of_handler : handler -> Json.t = "%identity"

let handler (tool : Tool.t) : handler = fun db input -> Tool.to_json (tool.run db input)

let definition (tool : Tool.t) handler =
  Json.record
    [
      ("name", text tool.name);
      ("description", text tool.description);
      ("whenToUse", text tool.when_to_use);
      ("whenNotToUse", text tool.when_not_to_use);
      ("sideEffects", text (Tool.side_effects tool));
      ("readOnly", Json.boolean tool.is_read_only);
      ("inputSchema", tool.schema.json);
      ("handler", of_handler handler);
      ("supportsClarification", Json.boolean tool.can_ask);
      ("targetKinds", Json.list text tool.targets);
      ("inputDescriptions", Json.record (List.map (fun (name, value) -> (name, text value)) tool.inputs));
      ("outputDescription", text tool.output);
    ]

let searchSoulsToolName = Shard_tools.search.name
let searchSoulsToolHandler = handler Shard_tools.search
let searchSoulsTool = definition Shard_tools.search searchSoulsToolHandler
let reviewSoulsToolName = Soul_tools.review.name
let reviewSoulsToolHandler = handler Soul_tools.review
let reviewSoulsTool = definition Soul_tools.review reviewSoulsToolHandler
let inspectSoulsItemToolName = Soul_tools.inspect.name
let inspectSoulsItemToolHandler = handler Soul_tools.inspect
let inspectSoulsItemTool = definition Soul_tools.inspect inspectSoulsItemToolHandler
let observeSoulToolName = Shard_tools.observe.name
let observeSoulToolHandler = handler Shard_tools.observe
let observeSoulTool = definition Shard_tools.observe observeSoulToolHandler
let refineSoulToolName = Soul_tools.refine.name
let refineSoulToolHandler = handler Soul_tools.refine
let refineSoulTool = definition Soul_tools.refine refineSoulToolHandler
let levelUpSoulToolName = Soul_tools.level_up.name
let levelUpSoulToolHandler = handler Soul_tools.level_up
let levelUpSoulTool = definition Soul_tools.level_up levelUpSoulToolHandler
let manageSoulToolName = Soul_tools.manage.name
let manageSoulToolHandler = handler Soul_tools.manage
let manageSoulTool = definition Soul_tools.manage manageSoulToolHandler
let traceSoulToolName = Trace_tools.write.name
let traceSoulToolHandler = handler Trace_tools.write
let traceSoulTool = definition Trace_tools.write traceSoulToolHandler
let reviewTracesToolName = Trace_tools.review.name
let reviewTracesToolHandler = handler Trace_tools.review
let reviewTracesTool = definition Trace_tools.review reviewTracesToolHandler

let soulsTools =
  Json.list Fun.id
    [
      searchSoulsTool;
      reviewSoulsTool;
      inspectSoulsItemTool;
      observeSoulTool;
      refineSoulTool;
      levelUpSoulTool;
      manageSoulTool;
      traceSoulTool;
      reviewTracesTool;
    ]

let listSoulsToolDefinitions () = Json.of_array (Array.copy (Json.to_array soulsTools))

let getSoulsToolByName name =
  Codec.nullable Fun.id
    (List.find_opt (fun tool -> field tool "name" = text name) (Json.items soulsTools))

let defineSoulsTool (tool : Json.t) = tool

let soulsToolMappings =
  Json.list
    (fun (source, (tool : Tool.t), action) ->
      Json.record
        ([ ("source", text source); ("tool", text tool.name) ] @ Codec.optional "action" text action))
    Tools.mappings

(* {1 Schema builders} *)

let typed kind description = Json.record [ ("type", text kind); ("description", description) ]
let stringSchema description = typed "string" description
let numberSchema description = typed "number" description
let integerSchema description = typed "integer" description
let booleanSchema description = typed "boolean" description
let nullableStringSchema description = typed "string" description

let arraySchema items description =
  Json.record [ ("type", text "array"); ("items", items); ("description", description) ]

let arrayOf kind description = arraySchema (Json.record [ ("type", text kind) ]) description
let integerArraySchema description = arrayOf "integer" description
let stringArraySchema description = arrayOf "string" description

let objectSchema properties required description =
  Json.record
    [
      ("type", text "object");
      ("properties", properties);
      ("required", Given.default (Json.list Fun.id []) required);
      ("description", description);
    ]

let enumSchema values description =
  Json.record [ ("type", text "string"); ("enum", values); ("description", description) ]

let oneOfSchema schemas description =
  Json.record [ ("oneOf", schemas); ("description", description) ]

(* {1 Results} *)

let toolWarning code message = Json.record [ ("code", code); ("message", message) ]

let result ~ok ~outcome summary body options =
  let filled name =
    let value = field options name in
    if List.is_empty (Json.items value) then [] else [ (name, value) ]
  in
  let entities = field options "entities" in
  Json.record
    ([
       ("ok", Json.boolean ok);
       ("outcome", text outcome);
       ("summary", summary);
       ("entities", if Json.is_nullish entities then Json.list Fun.id [] else entities);
       body;
     ]
    @ filled "next" @ filled "warnings")

let toolSuccess summary data options =
  result ~ok:true ~outcome:"success" summary ("data", data) options

let toolNoOp summary data options = result ~ok:true ~outcome:"no_op" summary ("data", data) options

let toolNeedsClarification code question missing options =
  let clarification =
    Json.record [ ("code", code); ("question", question); ("missing", missing) ]
  in
  result ~ok:false ~outcome:"needs_clarification" question ("clarification", clarification) options

let toolFailure kind code summary message options =
  let error = Json.record [ ("kind", kind); ("code", code); ("message", message) ] in
  result ~ok:false ~outcome:"error" summary ("error", error) options

let translateToolError (error : Json.t) options =
  try Fault.throw error
  with caught ->
    Tool.to_json
      (Tool.of_exn caught ?summary:(Input.text "summary" options)
         ~next:(Json.items (field options "next")))

(* {1 Hints and references} *)

let name_of value = if Json.is_nullish value then None else Some (Json.to_text value)
let inspectSoulsItemNext soul_id name = Tool.inspect soul_id ?name:(name_of name)
let soulEntityHint = inspectSoulsItemNext

let searchSoulsNext query soul_id =
  Tool.search ?query:(name_of query)
    ?soul_id:(if Json.is_undefined soul_id then None else Some (Json.to_int soul_id))
    ()

let reviewSoulsNext message = Tool.hint "review_view" message ~tool:reviewSoulsToolName []
let useToolNext tool message suggested = Tool.use tool message suggested

let observeSoulNext soul_id message =
  Tool.use observeSoulToolName message (Json.record [ ("soulId", Json.int soul_id) ])

let refineSoulNext action soul_id message = Tool.refine action soul_id message

let retryNext message suggested =
  Json.record [ ("kind", text "retry_with"); ("message", message); ("suggestedInput", suggested) ]

let soulNotFoundHints soul_id =
  Json.list Fun.id
    [
      Tool.use reviewSoulsToolName
        ("List souls to find the correct ID instead of " ^ Json.display soul_id ^ ".")
        Json.undefined;
    ]

let reference kind id title = Json.record [ ("kind", text kind); ("id", id); ("title", title) ]
let short value = text (Text.first 80 (Json.to_text value))
let toSoulIdRef id name = reference "soul" id name
let toSoulRef soul = reference "soul" (field soul "id") (field soul "name")
let toTraitIdRef id principle = reference "trait" id principle
let toTraitRef trait = reference "trait" (field trait "id") (field trait "principle")
let toShardIdRef id = Json.record [ ("kind", text "shard"); ("id", id) ]
let toShardRef shard = reference "shard" (field shard "id") (short (field shard "content"))
let toTraceRef trace = reference "trace" (field trace "id") (short (field trace "text"))

let summarizeCount count singular plural =
  let noun =
    if count = 1 then singular
    else if Json.is_nullish plural then singular ^ "s"
    else Json.to_text plural
  in
  Num.show count ^ " " ^ noun

let summarizeSoul id name = "\"" ^ Json.display name ^ "\" (ID: " ^ Json.display id ^ ")"
