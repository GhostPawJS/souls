(** The files of the prompt collections. *)

type entry = {
  external_id : string;
  name : string;
  description : string;
  content : string;
  category : string option;
  metadata : string option;  (** JSON *)
}

let wrong message = Fault.raise_ Ether_parse message

(** The name in small letters, with a dash for everything between letters and digits. *)
let external_id name =
  let name = Text.lowercase name in
  let size = Text.length name in
  let is_plain at =
    let code = Text.code name at in
    (code >= 97 && code <= 122) || (code >= 48 && code <= 57)
  in
  let rec skip kind at = if at < size && is_plain at = kind then skip kind (at + 1) else at in
  let rec parts at =
    if at >= size then []
    else
      let stop = skip (is_plain at) at in
      (if is_plain at then Text.sub name at (stop - at) else "-") :: parts stop
  in
  Text.concat "" (parts 0)

(* {1 CSV} *)

let quote = 34

(** Where the first of a few characters is, or the end. *)
let rec until stops text at =
  if at >= Text.length text || List.mem (Text.code text at) stops then at
  else until stops text (at + 1)

(** The end of a quoted field that starts at [at]; two quotes stand for one. *)
let rec closing_quote text at =
  match Text.find_from text at "\"" with
  | -1 -> Text.length text
  | found when found + 1 < Text.length text && Text.code text (found + 1) = quote ->
      closing_quote text (found + 2)
  | found -> found

(** The fields of the row at [at], and where the next one starts. *)
let csv_row text at =
  let size = Text.length text in
  let rec fields known at =
    if at >= size then (List.rev known, at)
    else
      let field, stop =
        if Text.code text at = quote then
          let stop = closing_quote text (at + 1) in
          ( Text.replace_all (Text.sub text (at + 1) (stop - at - 1)) "\"\"" "\"",
            min size (stop + 1) )
        else
          let stop = until [ 44; 10; 13 ] text at in
          (Text.sub text at (stop - at), stop)
      in
      let known = field :: known in
      if stop >= size then (List.rev known, stop)
      else
        match Text.code text stop with
        | 13 when stop + 1 < size && Text.code text (stop + 1) = 10 -> (List.rev known, stop + 2)
        | 10 | 13 -> (List.rev known, stop + 1)
        | 44 -> fields known (stop + 1)
        (* Text right behind a closing quote is a field of its own. *)
        | _ -> fields known stop
  in
  fields [] at

let csv_rows text =
  let rec rows known at =
    if at >= Text.length text then List.rev known
    else
      match csv_row text at with
      | [ "" ], next -> rows known next
      | row, next -> rows (row :: known) next
  in
  rows [] 0

let of_csv text =
  match csv_rows text with
  | [] | [ _ ] -> wrong "CSV source contains no data rows."
  | headers :: rows ->
      let headers = List.map Text.trim headers in
      (* Of columns with the same name, the last one counts. *)
      let column name =
        snd
          (List.fold_left
             (fun (at, found) header -> (at + 1, if header = name then Some at else found))
             (0, None) headers)
      in
      let act = column "act" and prompt = column "prompt" in
      let kind = column "type" and contributor = column "contributor" in
      if act = None || prompt = None then
        wrong "CSV missing required \"act\" and \"prompt\" columns.";
      let field row column =
        match Option.bind column (List.nth_opt row) with Some value -> value | None -> ""
      in
      List.filter_map
        (fun row ->
          let name = Text.trim (field row act) and content = Text.trim (field row prompt) in
          let category = Text.trim (field row kind) and by = field row contributor in
          if name = "" || content = "" then None
          else
            Some
              {
                external_id = external_id name;
                name;
                description = "";
                content;
                category = (if category = "" then None else Some category);
                metadata =
                  (if by = "" then None
                   else
                     Some
                       (Json.print (Json.record [ ("contributor", Json.text (Text.trim by)) ])));
              })
        rows

(* {1 JSON} *)

(** A text of a prompt, blank when it is missing or [null]. Anything else makes the whole source
    wrong, so that what is known of it stays. *)
let said record name =
  let value = Json.get record name in
  if Json.is_nullish value then ""
  else if Json.is_text value then Text.trim (Json.to_text value)
  else wrong ("JSON prompt whose \"" ^ name ^ "\" is not text.")

(** The name of its file, which was always stored as SQLite writes it. *)
let file_of prompt =
  let file = Json.get (Json.get prompt "metadata") "original_filename" in
  if Json.is_nullish file then None
  else if Json.is_text file then Some (Json.to_text file)
  else if Json.is_number file then
    let number = Json.to_number file in
    Some (Num.to_string number ^ if Num.is_integer number then ".0" else "")
  else wrong "JSON prompt whose \"original_filename\" is not text."

let of_prompt prompt =
  if Json.is_null prompt then wrong "JSON prompt is null.";
  let data = Json.get prompt "full_data" and features = Json.get prompt "features" in
  let content = Json.get data "System Prompt" in
  let content = if Json.is_text content then Text.trim (Json.to_text content) else "" in
  let name = if content = "" then "" else said prompt "agent_name" in
  if name = "" then None
  else
    let created = Json.get data "Creation Date" in
    let created = if Json.is_truthy created then [ ("creationDate", created) ] else [] in
    let metadata =
      List.fold_left
        (fun fields (name, value) ->
          if Json.is_true value then Json.assign fields name value else fields)
        created (Json.fields features)
    in
    Some
      {
        external_id = Option.value (file_of prompt) ~default:(external_id name);
        name;
        description = said prompt "description";
        content;
        category = (if Json.is_truthy (Json.get features "is_agent") then Some "agent" else None);
        metadata =
          (if List.is_empty metadata then None else Some (Json.print (Json.record metadata)));
      }

let of_json text =
  match Json.parse text with
  | exception error when Fault.is_own error -> wrong "Failed to parse JSON response."
  | data ->
      let prompts = Json.get data "prompts" in
      if not (Json.is_array prompts) then wrong "JSON missing \"prompts\" array.";
      List.filter_map of_prompt (Json.items prompts)

let parse ~kind text =
  match kind with
  | "github-csv" -> of_csv text
  | "github-json" -> of_json text
  | _ -> Fault.raise_ Ether_not_found ("Unknown source kind: " ^ kind)
