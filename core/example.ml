(** Example inputs for schemas, shown when an input is wrong. *)

(** What an action needs beyond what the schema requires, as optional fields serve several. *)
let needed tool action =
  match (tool, action) with
  | "manage_soul", "create" -> [ "name"; "essence"; "description" ]
  | "manage_soul", ("update" | "retire" | "awaken") -> [ "soulId" ]
  | "observe_soul", "drop" -> [ "content"; "source"; "soulIds" ]
  | "observe_soul", "drop_batch" -> [ "shards" ]
  | "observe_soul", "reveal" -> [ "shardIds" ]
  | "refine_soul", "add_trait" -> [ "soulId"; "principle"; "provenance" ]
  | "refine_soul", "revise_trait" -> [ "traitId"; "principle"; "provenance" ]
  | "refine_soul", ("revert_trait" | "reactivate_trait") -> [ "traitId" ]
  | "refine_soul", "cite_shard" -> [ "traitId"; "shardId" ]
  | "refine_soul", "stamp_attuned" -> [ "soulId" ]
  | "level_up_soul", ("validate" | "execute") -> [ "plan" ]
  | _ -> []

let text = function
  | "name" -> "Reviewer"
  | "query" -> "review"
  | "essence" -> "Read intent before details."
  | "description" -> "Code review identity"
  | "content" -> "Observed careful review."
  | "source" -> "manual_review"
  | "principle" -> "Check intent before details."
  | "provenance" -> "Repeated review observations."
  | "newEssence" -> "Review intent and evidence."
  | _ -> "..."

let rec of_schema ?action (schema : Json_schema.t) ~name =
  match (schema.enum, schema.one_of, schema.types) with
  | first :: _, _, _ -> first
  | [], first :: _, _ -> of_schema first ~name
  | [], [], [ "array" ] -> Json.list Fun.id []
  | [], [], [ ("integer" | "number") ] -> Json.int 1
  | [], [], [ "boolean" ] -> Json.boolean false
  | [], [], types when types = [ "object" ] || not (List.is_empty schema.properties) ->
      let actions =
        match List.assoc_opt "action" schema.properties with
        | Some (property : Json_schema.t) -> List.map Json.display property.enum
        | None -> []
      in
      let action =
        match (action, actions) with
        | Some given, _ :: _ when not (List.mem given actions) -> Some (List.hd actions)
        | None, first :: _ -> Some first
        | _ -> action
      in
      let extra = needed name (Option.value action ~default:"") in
      let names =
        schema.required @ List.filter (fun name -> not (List.mem name schema.required)) extra
      in
      let value name =
        match action with
        | Some action when name = "action" -> Json.text action
        | _ ->
            of_schema ~name
              (Option.value (List.assoc_opt name schema.properties) ~default:Json_schema.any)
      in
      Json.record (List.map (fun name -> (name, value name)) names)
  | _ -> Json.text (text name)

(** An input that the named tool accepts for the action of [input]. *)
let input schema ~name input =
  let given = Json.get input "action" in
  match if Json.is_truthy given then Some (if Json.is_text given then Json.to_text given else "") else None with
  | (None | Some "record") when name = "trace_soul" ->
      Json.parse {|{"action":"record","text":"Review the draft","souls":[{"soul":1,"role":"owner"}]}|}
  | action -> of_schema schema ~name ?action
