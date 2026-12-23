(** Shorter ways to write input on the command line, as the tools expect them. *)

let text_of = Json.display
let is_given value = not (Json.is_undefined value)

(** Numbers that may be written together, with commas between them. *)
let numbers values =
  Json.list
    (fun part -> Json.number (Num.of_text part))
    (Slice.concat_map (fun value -> Text.split_on "," (text_of value)) (Json.items values))

let roles = [ "owner"; "counterpart"; "subject"; "0"; "1"; "2" ]

(** [soul:role], where the role may be missing. *)
let link value =
  let text = text_of value in
  let suffix = List.find_opt (fun role -> Text.ends_with text (":" ^ role)) roles in
  let soul, role =
    match suffix with
    | None -> (text, Json.text "owner")
    | Some role ->
        ( Text.sub text 0 (Text.length text - Text.length role - 1),
          if Text.is_digits role then Json.number (Num.of_text role) else Json.text role )
  in
  Json.record [ ("soul", Json.text soul); ("role", role) ]

let without names = List.filter (fun (name, _) -> not (List.mem name names))

(** Replaces the short fields by the ones that the tool knows. *)
let trace fields =
  let get = Json.get (Json.record fields) in
  let set name value fields = Json.assign fields name value in
  let when_ condition change fields = if condition then change fields else fields in
  let unless_none convert value = if value = Json.text "none" then Json.null else convert value in
  let weight = get "weight" and settled = get "settled" and at = get "at" in
  fields
  |> when_ (Json.is_array (get "supersedes")) (set "supersedes" (numbers (get "supersedes")))
  |> when_ (Json.is_array (get "soul")) (set "souls" (Json.list link (Json.items (get "soul"))))
  |> when_ (is_given (get "tag")) (set "tags" (get "tag"))
  |> when_ (is_given (get "due")) (set "dueAt" (unless_none Fun.id (get "due")))
  |> when_ (Json.is_text weight)
       (set "weight"
          (unless_none (fun value -> Json.number (Num.of_text (Json.to_text value))) weight))
  |> when_ (is_given settled)
       (set "settle"
          (Json.record
             ([ ("as", settled); ("reason", get "reason") ] @ if is_given at then [ ("at", at) ] else [])))
  |> without [ "settled"; "soul"; "tag"; "due" ]

let traces fields =
  let get = Json.get (Json.record fields) in
  let set name value fields = Json.assign fields name value in
  let tag = get "tag" and excluded = get "excludeTag" and role = get "role" in
  let soul = get "soul" and other = get "with" in
  let fields =
    if Json.is_array tag then
      without [ "tag" ]
        (set "tags" (Json.list Fun.id (Json.items (get "tags") @ Json.items tag)) fields)
    else fields
  in
  let fields = if is_given excluded then set "excludeTags" excluded fields else fields in
  let fields =
    if List.exists (fun digit -> role = Json.text digit) [ "0"; "1"; "2" ] then
      set "role" (Json.number (Num.of_text (Json.to_text role))) fields
    else fields
  in
  let fields = if is_given soul then set "soulId" soul fields else fields in
  let fields = if is_given other then set "withSoulId" other fields else fields in
  without [ "excludeTag"; "soul"; "with" ] fields

let observation fields =
  let get = Json.get (Json.record fields) in
  let traces = get "traceIds" and occurred = get "occurredAt" in
  let fields =
    if Json.is_array traces then Json.assign fields "traceIds" (numbers traces) else fields
  in
  if Json.is_text occurred && Text.is_digits (Json.to_text occurred) then
    Json.assign fields "occurredAt" (Json.number (Num.of_text (Json.to_text occurred)))
  else fields

let prepare (tool : Tool.t) fields =
  match tool.name with
  | "trace_soul" -> trace fields
  | "review_traces" -> traces fields
  | "observe_soul" -> observation fields
  | _ -> fields

(* {1 Batches} *)

let is_batch token = token = "--batch" || Text.starts_with token "--batch="
let shared = [ "--tz"; "--created-at"; "--updated-at" ]

(** Splits the arguments into fields that all lines share, and the rest. *)
let rec defaults fields rest = function
  | [] -> (fields, List.rev rest)
  | "--import" :: tokens -> defaults (Json.assign fields "import" (Json.boolean true)) rest tokens
  | token :: tokens -> (
      let flag, inline = Args.split_flag token in
      if not (List.mem flag shared) then defaults fields (token :: rest) tokens
      else
        let set value = Json.assign fields (Args.camel (Args.strip "--" flag)) value in
        match (inline, tokens) with
        | Some value, _ -> defaults (set (Json.text value)) rest tokens
        | None, value :: tokens -> defaults (set (Json.text value)) rest tokens
        | None, [] -> defaults (set Json.undefined) rest [])

(** The items of a file with a JSON object a line, and the numbers of their lines. *)
let items raw defaults =
  let import = List.filter (fun (name, _) -> name = "import") defaults in
  let item index line =
    if Text.is_blank line then None
    else
      match Json.parse line with
      | json when Json.is_object json ->
          let assign = List.fold_left (fun fields (name, value) -> Json.assign fields name value) in
          let fields = assign defaults (Json.fields json) in
          Some (index + 1, Json.record (assign fields (("action", Json.text "record") :: import)))
      | _ | (exception _) ->
          Args.usage ("Line " ^ Num.show (index + 1) ^ ": invalid JSON object")
  in
  List.filter_map Fun.id (List.mapi item (Text.lines raw))

(** Turns [trace record --batch file] into a plain call of the tool; [None] for anything else. *)
let batch argv =
  let rec around before = function
    | "trace" :: "record" :: rest -> Some (List.rev_append before rest)
    | "trace" :: _ | [] -> None
    | token :: rest -> around (token :: before) rest
  in
  let rec cut before = function
    | token :: rest when is_batch token -> (
        match (Args.split_flag token, rest) with
        | (_, Some path), _ -> (path, List.rev_append before rest)
        | (_, None), path :: rest -> (path, List.rev_append before rest)
        | _, [] -> ("", []))
    | token :: rest -> cut (token :: before) rest
    | [] -> ("", [])
  in
  if List.mem "--help" argv || List.mem "-h" argv || not (List.exists is_batch argv) then None
  else
    match around [] argv with
    | None -> None
    | Some rest ->
        let path, rest = cut [] rest in
        if path = "" || Text.starts_with path "--" then
          Args.usage "--batch requires a JSONL path or -";
        let raw = Args.read_file path in
        let defaults, rest = defaults [] [] rest in
        let items = items raw defaults in
        let input =
          Json.record
            [
              ("action", Json.text "record_batch");
              ("items", Json.list snd items);
              ("batchLines", Json.list (fun (line, _) -> Json.int line) items);
            ]
        in
        Some ("call" :: "trace_soul" :: Json.print input :: rest)
