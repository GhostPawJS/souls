(** What tools are and what they answer. *)

type answer = { is_ok : bool; fields : (string * Json.t) list }

type t = {
  name : string;
  description : string;
  when_to_use : string;
  when_not_to_use : string;
  is_read_only : bool;
  schema : Json_schema.t;
  can_ask : bool;  (** may answer with a question *)
  targets : string list;
  inputs : (string * string) list;  (** what to know about some of the fields *)
  output : string;
  run : Db.t -> Json.t -> answer;
}

let to_json answer = Json.record answer.fields
let side_effects tool = if tool.is_read_only then "none" else "writes_state"
let text = Json.text

(* {1 Answers} *)

let answer ?(entities = []) ?(next = []) ?(warnings = []) ~outcome summary body =
  let is_ok = outcome = "success" in
  {
    is_ok;
    fields =
      [
        ("ok", Json.boolean is_ok);
        ("outcome", text outcome);
        ("summary", text summary);
        ("entities", Json.list Fun.id entities);
        body;
      ]
      @ Codec.unless_empty "next" (Json.list Fun.id) next
      @ Codec.unless_empty "warnings" (Json.list Fun.id) warnings;
  }

let success ?entities ?next ?warnings summary data =
  answer ?entities ?next ?warnings ~outcome:"success" summary ("data", data)

let ask ?summary question missing =
  answer ~outcome:"needs_clarification"
    (Option.value summary ~default:question)
    ( "clarification",
      Json.record
        [
          ("code", text "missing_required_choice");
          ("question", text question);
          ("missing", Json.list text missing);
        ] )

(** Asks for those of the fields that [input] lacks or leaves blank. *)
let ask_for input names ~summary question =
  ask ~summary question (List.filter (fun name -> not (Json.is_truthy (Json.get input name))) names)

let has input names = List.for_all (fun name -> Json.is_truthy (Json.get input name)) names

let failure ?next ?recovery ~kind ~code summary message =
  answer ?next ~outcome:"error" summary
    ( "error",
      Json.record
        ([ ("kind", text kind); ("code", text code); ("message", text message) ]
        @ Codec.optional "recovery" text recovery) )

let warning code message = Json.record [ ("code", text code); ("message", text message) ]

(* {1 References} *)

let reference kind id title = Json.record [ ("kind", text kind); ("id", Json.int id); ("title", title) ]
let soul_id_ref id = reference "soul" id Json.undefined
let soul_ref (soul : Soul.t) = reference "soul" soul.id (text soul.name)
let trait_ref (trait : Trait.t) = reference "trait" trait.id (text trait.principle)
let shard_ref (shard : Shard.t) = reference "shard" shard.id (text (Text.first 80 shard.content))
let trace_ref (trace : Trace.t) = reference "trace" trace.id (text (Text.first 80 trace.text))

(* {1 What to do next} *)

let hint kind message ~tool rest =
  Json.record ([ ("kind", text kind); ("message", text message); ("tool", text tool) ] @ rest)

let use tool message suggested = hint "use_tool" message ~tool [ ("suggestedInput", suggested) ]

let inspect ?name id =
  let subject =
    match name with Some name when name <> "" -> "\"" ^ name ^ "\"" | _ -> Num.show id
  in
  hint "inspect_item"
    ("Inspect soul " ^ subject ^ ".")
    ~tool:"inspect_souls_item"
    [ ("suggestedInput", Json.record [ ("soulId", Json.int id) ]) ]

let search ?query ?soul_id () =
  let query = match query with Some "" -> None | query -> query in
  let message =
    match query with
    | Some query -> "Search shards for \"" ^ query ^ "\"."
    | None -> "Browse pending shards."
  in
  let input = Codec.optional "query" text query @ Codec.optional "soulId" Json.int soul_id in
  use "search_souls" message (if List.is_empty input then Json.undefined else Json.record input)

let refine action soul_id message =
  use "refine_soul" message
    (Json.record [ ("action", text action); ("soulId", Json.int soul_id) ])

let review_trace id =
  use "review_traces" "Review this trace."
    (Json.record [ ("view", text "show"); ("id", Json.int id) ])

(* {1 Failures} *)

let lookup_hints () =
  [
    use "search_souls" "Search shards to find relevant data." Json.undefined;
    use "review_souls" "List all souls to find the correct ID." Json.undefined;
  ]

(** What a raised error becomes. *)
let of_exn ?summary ?(next = []) ?recovery error =
  let message = Fault.message error in
  let known kind code hints advice =
    failure ~kind ~code
      ~next:(next @ hints)
      ?recovery:(if recovery = None then advice else recovery)
      (Option.value summary ~default:message)
      message
  in
  match Fault.code error with
  | Some Conflict -> known "domain" "conflict" [] None
  | Some Not_found ->
      known "domain" "not_found" (lookup_hints ())
        (Some "Use search_souls or review_souls to find the correct ID.")
  | Some Validation ->
      known "protocol" "invalid_input" []
        (Some (message ^ "; inspect the tool schema and supply the required fields."))
  | Some State -> known "domain" "invalid_state" [] None
  | Some _ -> known "system" "system_error" [] None
  | None ->
      failure ~kind:"system" ~code:"system_error" ?recovery
        (Option.value summary ~default:"An unexpected error occurred.")
        message

(** Answers valid input with [run]; whatever goes wrong becomes a failure. [invalid] replaces the
    advice for wrong input, [recovery] all advice. *)
let guard ?recovery ?(invalid = recovery) schema ~name ~failed run db input =
  match Json_schema.validate schema input with
  | [] -> ( try run db input with error when not (Fault.is_foreign error) -> of_exn ~summary:failed ?recovery error)
  | problems ->
      let message = Text.concat "; " problems in
      let recovery =
        match invalid with
        | Some advice -> advice
        | None -> message ^ "; pass " ^ Json.print (Example.input schema ~name input)
      in
      failure ~kind:"protocol" ~code:"invalid_input" ~recovery message message

(* {1 Input} *)

(** Souls may be named by number, [ext:] reference, slug or name; from here on it is the number. *)
let rec resolve db input =
  let id value = if Json.is_text value then Json.int (Soul.resolve db (Json.to_text value)) else value in
  let each name decode fields =
    let value = Json.get input name in
    if Json.is_array value then Json.assign fields name (Json.list decode (Json.items value))
    else fields
  in
  let fields = Json.fields input in
  let soul = Json.get input "soulId" in
  let fields = if Json.is_text soul then Json.assign fields "soulId" (id soul) else fields in
  Json.record (each "shards" (resolve db) (each "soulIds" id fields))

let count number singular = Num.show number ^ " " ^ singular ^ if number = 1 then "" else "s"

(* {1 Schemas} *)

let soul_reference description =
  Json_schema.(
    one_of
      ~description:(description ^ " Accepts numeric id, ext: reference, slug, or name.")
      [ integer description; string description ])

let readiness_schema =
  Json_schema.
    [
      ("minSourceDiversity", integer "Minimum source diversity (default 2).");
      ("minSpreadDays", number "Minimum occurrence spread in days (default 1).");
      ("readiness", enum [ "converged"; "legacy" ]);
      ("minClusterSize", integer "Minimum converged cluster size, default 3.");
    ]

(** The checks that tools offer; the rest keeps its defaults. *)
let checks input : Readiness.options =
  let default = Readiness.defaults in
  {
    (Input.readiness input) with
    threshold = default.threshold;
    cluster_threshold = default.cluster_threshold;
    expiry_days = default.expiry_days;
    now = None;
  }
