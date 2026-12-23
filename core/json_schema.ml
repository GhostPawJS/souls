(** The JSON Schema subset spoken by every tool: construction, printing and validation. *)

type t = {
  types : string list;
  description : string option;
  properties : (string * t) list;
  required : string list;
  enum : Json.t list;
  items : t option;
  one_of : t list;
  json : Json.t;  (** the schema exactly as published *)
}

(** Reads a schema in its published form. *)
let rec of_json json =
  let field name = Json.get json name in
  let list name = Json.items (field name) in
  let kind = field "type" and description = field "description" in
  {
    types =
      (if Json.is_text kind then [ Json.to_text kind ] else List.map Json.to_text (Json.items kind));
    description = (if Json.is_text description then Some (Json.to_text description) else None);
    properties = List.map (fun (name, value) -> (name, of_json value)) (Json.fields (field "properties"));
    required = List.map Json.to_text (list "required");
    enum = list "enum";
    items = (if Json.is_object (field "items") then Some (of_json (field "items")) else None);
    one_of = List.map of_json (list "oneOf");
    json;
  }

let any =
  {
    types = [];
    description = None;
    properties = [];
    required = [];
    enum = [];
    items = None;
    one_of = [];
    json = Json.record [];
  }

let make ?description ?types fields schema =
  let described = match description with Some it -> [ ("description", Json.text it) ] | None -> [] in
  let kind =
    match types with
    | None -> []
    | Some [ kind ] -> [ ("type", Json.text kind) ]
    | Some kinds -> [ ("type", Json.list Json.text kinds) ]
  in
  {
    schema with
    types = Option.value types ~default:[];
    description;
    json = Json.record (kind @ fields @ described);
  }

(** A value of one type that needs no words. *)
let plain kind = make ~types:[ kind ] [] any

let described kind description = make ~types:[ kind ] ~description [] any
let string = described "string"
let number = described "number"
let integer = described "integer"
let boolean = described "boolean"

let choice ?description kind values =
  make ?description ~types:[ kind ] [ ("enum", Json.list Fun.id values) ] { any with enum = values }

let enum ?description values = choice ?description "string" (List.map Json.text values)

let list_of ?description ?(types = [ "array" ]) items =
  make ?description ~types [ ("items", items.json) ] { any with items = Some items }

let one_of ?description branches =
  make ?description
    [ ("oneOf", Json.list (fun branch -> branch.json) branches) ]
    { any with one_of = branches }

let object_ ?description ?(required = []) properties =
  let described =
    match description with Some description -> Json.text description | None -> Json.undefined
  in
  {
    any with
    types = [ "object" ];
    description;
    properties;
    required;
    json =
      Json.record
        [
          ("type", Json.text "object");
          ("properties", Json.record (List.map (fun (name, schema) -> (name, schema.json)) properties));
          ("required", Json.list Json.text required);
          ("description", described);
        ];
  }

(** The same object with other or additional properties. *)
let extend schema properties =
  let merged =
    List.fold_left (fun all (name, property) -> Json.assign all name property) schema.properties properties
  in
  object_ ?description:schema.description ~required:schema.required merged

let kind_name schema = match schema.types with [] -> None | types -> Some (Text.concat "," types)

let matches input = function
  | "object" -> Json.is_object input
  | "array" -> Json.is_array input
  | "integer" -> Json.is_number input && Num.is_integer (Json.to_number input)
  | "number" -> Json.is_number input && Num.is_finite (Json.to_number input)
  | "null" -> Json.is_null input
  | "string" -> Json.is_text input
  | "boolean" -> Json.is_boolean input
  | _ -> false

(** Problems in document order; the empty list means valid. *)
let rec validate ?(path = "$") schema input =
  (* A list of choices that is there but empty allows nothing. *)
  let fails name holds choices =
    Json.is_truthy (Json.get schema.json name) && not (List.exists holds choices)
  in
  if fails "type" (matches input) schema.types then
    [ path ^ ": expected " ^ Text.concat "," schema.types ]
  else
    let enum =
      let printed = lazy (Json.print input) in
      if fails "enum" (fun value -> Json.print value = Lazy.force printed) schema.enum then
        [ path ^ ": expected one of " ^ Json.print (Json.list Fun.id schema.enum) ]
      else []
    in
    let branches =
      let fits branch = List.is_empty (validate ~path branch input) in
      if not (fails "oneOf" fits schema.one_of) then []
      else
        let name branch = Option.value (kind_name branch) ~default:"valid value" in
        [ path ^ ": expected " ^ Text.concat " or " (List.map name schema.one_of) ]
    in
    let nested =
      if Json.is_object input then
        List.filter_map
          (fun name ->
            if Json.has input name then None else Some (path ^ "." ^ name ^ ": required"))
          schema.required
        @ Slice.concat_map
            (fun (name, property) ->
              if Json.has input name then
                validate ~path:(path ^ "." ^ name) property (Json.get input name)
              else [])
            schema.properties
      else
        match schema.items with
        | Some items when Json.is_array input ->
            List.mapi (fun index value -> (index, value)) (Json.items input)
            |> Slice.concat_map (fun (index, value) ->
                   validate ~path:(path ^ "[" ^ Num.show index ^ "]") items value)
        | _ -> []
    in
    enum @ branches @ nested
