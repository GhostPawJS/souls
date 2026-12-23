(** Command-line arguments: parsing them, and explaining them. *)

type kind =
  | String
  | Number
  | Integer
  | Boolean
  | Json
  | Json_lines  (** a JSON array, or a JSON value a line *)
  | List of kind  (** given again and again, or as a JSON array *)

type t = {
  name : string;
  kind : kind;
  shown : string;  (** the name of the kind in the help *)
  description : string;
  enum : Json.t list;
  is_required : bool;
  is_variadic : bool;  (** takes all remaining words *)
  is_file : bool;
      (** [@path] stands for the contents of a file, [@-] for the standard input and [@@text] for
          [@text] *)
}

type spec = { command : string; about : string; flags : t list; positionals : t list }

let make ?(description = "") ?(enum = []) ?(is_required = false) name kind shown =
  { name; kind; shown; description; enum; is_required; is_variadic = false; is_file = false }

let usage message = Fault.raise_ Usage message

(* {1 Names} *)

(** [soulId] as [soul-id]. *)
let kebab name =
  let letter at =
    let code = Text.code name at in
    if code >= 65 && code <= 90 then "-" ^ Text.lowercase_ascii (Text.sub name at 1)
    else Text.sub name at 1
  in
  Text.concat "" (List.init (Text.length name) letter)

(** [soul-id] as [soulId]. *)
let camel name =
  match Text.split_on "-" name with
  | [] -> name
  | first :: rest -> first ^ Text.concat "" (List.map Text.capitalize rest)

let key argument = camel argument.name

let strip prefix text =
  if Text.starts_with text prefix then
    let from = Text.length prefix in
    Text.sub text from (Text.length text - from)
  else text

(** Splits [--name=value]. *)
let split_flag token =
  match Text.index token "=" with
  | Some at -> (Text.sub token 0 at, Some (Text.sub token (at + 1) (Text.length token - at - 1)))
  | None -> (token, None)

(* {1 Values} *)

(** Reads a file, or standard input for [-]. *)
let read_file path =
  match Host.read_file path with
  | Content text -> text
  | Missing -> Fault.other ("ENOENT: no such file or directory, open '" ^ path ^ "'")
  | Unreadable when Host.is_directory path -> Fault.other "EISDIR: illegal operation on a directory, read"
  | Unreadable when not (Host.is_directory (Host.dirname path)) ->
      Fault.other ("ENOTDIR: not a directory, open '" ^ path ^ "'")
  | Unreadable -> Fault.other ("EACCES: permission denied, open '" ^ path ^ "'")

let read_value raw name =
  if not (Text.starts_with raw "@") then raw
  else
    match strip "@" raw with
    | "" -> usage ("Empty file path for " ^ name ^ "; use @@ for a literal leading @")
    | path when Text.starts_with path "@" -> path
    | path -> (
        match Host.read_file path with
        | Content text -> text
        | Missing | Unreadable ->
            usage ("Cannot read value file for " ^ name ^ ": " ^ path ^ " (use @@ for a literal leading @)"))

let parse_json value = match Json.parse value with json -> Some json | exception error when Fault.is_own error -> None

let parse_lines value =
  match parse_json value with
  | Some json when Json.is_array json -> Some json
  | Some json -> Some (Json.list Fun.id [ json ])
  | None ->
      let lines = List.filter (fun line -> not (Text.is_blank line)) (Text.lines value) in
      let values = List.filter_map parse_json lines in
      if List.length values = List.length lines then Some (Json.list Fun.id values) else None

let convert argument kind raw =
  let value = if argument.is_file then read_value raw argument.name else raw in
  let json = function
    | Some json -> json
    | None -> usage ("Invalid JSON for " ^ argument.name)
  in
  let number ~name accepts =
    let number = Num.of_text value in
    if Text.is_blank value || not (accepts number) then
      usage ("Expected " ^ name ^ " for " ^ argument.name ^ ": " ^ value)
    else Json.number number
  in
  let result =
    match kind with
    | String | List _ -> Json.text value
    | Number -> number ~name:"number" Num.is_finite
    | Integer -> number ~name:"integer" Num.is_integer
    | Boolean -> (
        match value with
        | "true" -> Json.boolean true
        | "false" -> Json.boolean false
        | _ -> usage ("Expected boolean for " ^ argument.name))
    | Json -> json (parse_json value)
    | Json_lines -> json (parse_lines value)
  in
  if List.is_empty argument.enum || List.mem result argument.enum then result
  else usage (argument.name ^ " must be one of: " ^ Text.concat ", " (List.map Json.display argument.enum))

let convert_list argument kind raw =
  let one item = convert argument kind (if Json.is_text item then Json.to_text item else Json.print item) in
  if not (Text.starts_with raw "[") then [ convert argument kind raw ]
  else
    match parse_json raw with
    | Some items -> List.map one (Json.items items)
    | None -> usage ("Invalid JSON array for " ^ argument.name)

(* {1 Parsing} *)

let is_letter code = (code >= 97 && code <= 122) || (code >= 65 && code <= 90)

let looks_like_flag token =
  Text.length token > 2 && Text.starts_with token "--" && is_letter (Text.code token 2)

let unknown_flag flag name flags =
  let prefix = Text.sub name 0 (min 3 (Text.length name)) in
  let similar =
    if prefix = "" then None else List.find_opt (fun known -> Text.starts_with known.name prefix) flags
  in
  usage
    ("Unknown flag: " ^ flag
    ^ match similar with Some known -> "; did you mean --" ^ known.name ^ "?" | None -> "")

(** The values by key, in the order in which they were first given. *)
let parse argv spec =
  let given argument values =
    match List.assoc_opt (key argument) values with Some list -> Json.items list | None -> []
  in
  let assign argument values raw =
    Json.assign values (key argument)
      (match argument.kind with
      | List kind -> Json.list Fun.id (given argument values @ convert_list argument kind raw)
      | kind -> convert argument kind raw)
  in
  let rec scan values positions = function
    | [] -> (values, List.rev positions)
    | "--" :: rest -> (values, List.rev_append positions rest)
    | token :: rest when token = "-" || not (Text.starts_with token "-") ->
        scan values (token :: positions) rest
    | token :: rest -> (
        let flag, inline = split_flag token in
        let is_negative = Text.starts_with flag "--no-" in
        let bare = if Text.starts_with flag "--" then strip "--" flag else strip "-" flag in
        let name = strip "no-" bare in
        match List.find_opt (fun known -> known.name = name || key known = name) spec.flags with
        | None -> unknown_flag flag name spec.flags
        | Some argument when is_negative && argument.kind <> Boolean ->
            usage ("--no-" ^ argument.name ^ " requires a boolean flag")
        | Some argument -> (
            match (inline, rest) with
            | Some raw, _ -> scan (assign argument values raw) positions rest
            | None, _ when argument.kind = Boolean ->
                scan (assign argument values (Bool.to_string (not is_negative))) positions rest
            | None, raw :: rest when not (looks_like_flag raw) ->
                scan (assign argument values raw) positions rest
            | None, _ -> usage ("Missing value: --" ^ argument.name)))
  in
  let rec place values words arguments =
    match (words, arguments) with
    | [], _ -> values
    | word :: _, [] -> usage ("Unexpected positional: " ^ word)
    | _, argument :: _ when argument.is_variadic ->
        Json.assign values (key argument) (Json.list (convert argument argument.kind) words)
    | word :: words, argument :: arguments ->
        let value = convert argument argument.kind word in
        (match List.assoc_opt (key argument) values with
        | Some flag when argument.name = "traitId" && flag <> value ->
            usage ("Positional " ^ argument.name ^ " disagrees with --" ^ kebab argument.name)
        | _ -> ());
        place (Json.assign values (key argument) value) words arguments
  in
  let values, words = scan [] [] argv in
  let values = place values words spec.positionals in
  List.iter
    (fun argument ->
      if argument.is_required && not (List.mem_assoc (key argument) values) then
        usage ("Missing required argument: " ^ argument.name))
    spec.positionals;
  values

(* {1 Help} *)

let help spec =
  let describe argument =
    argument.shown
    ^ (match argument.kind with
      | List _ when not argument.is_variadic ->
          " (repeatable; JSON array accepted; commas are literal)"
      | _ -> "")
    ^ (if List.is_empty argument.enum then ""
       else " (" ^ Text.concat "|" (List.map Json.display argument.enum) ^ ")")
    ^ (if argument.is_file then " (@file, @- stdin, @@ literal @)" else "")
    ^ "  " ^ argument.description
  in
  let lines prefix arguments =
    Text.concat "\n"
      (List.map (fun argument -> prefix ^ argument.name ^ "  " ^ describe argument) arguments)
  in
  let place argument = "<" ^ argument.name ^ (if argument.is_variadic then "..." else "") ^ ">" in
  "Usage: " ^ spec.command ^ " "
  ^ Text.concat " " (List.map place spec.positionals)
  ^ " [flags]\n" ^ spec.about ^ "\n\nPositionals:\n" ^ lines "  " spec.positionals ^ "\nFlags:\n"
  ^ lines "  --" spec.flags ^ "\n"
