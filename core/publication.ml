(** Souls as prompts: rendered, written into files between two markers, and compared with them. *)

(* {1 Rendering} *)

type order = Citations | Density  (** citations a day *)
type commitments = Open | Due

type options = {
  order : order;
  include_provenance : bool;
  commitments : commitments option;
  now : float option;
}

let plain = { order = Citations; include_provenance = false; commitments = None; now = None }

type trait = { id : int; principle : string; provenance : string }

(** Active traits, the best evidenced first. *)
let traits db soul_id options =
  let order, params =
    match options.order with
    | Citations -> ("citations", [])
    | Density ->
        let now = match options.now with Some now -> now | None -> Clock.now () in
        ("citations * 1.0 / MAX(1, (? - t.created_at) / 86400000.0)", [ Db.of_real now ])
  in
  Db.all db
    ("SELECT t.id AS id, t.principle AS principle, t.provenance AS provenance, COUNT(DISTINCT sc.shard_id) AS citations FROM soul_traits t LEFT JOIN shard_citations sc ON sc.trait_id = t.id AND (SELECT withdrawn_at IS NULL FROM soul_shards WHERE id = sc.shard_id) WHERE t.soul_id = ? AND t.status = 'active' GROUP BY t.id ORDER BY "
    ^ order ^ " DESC, t.created_at ASC")
    (Db.of_int soul_id :: params)
    (fun row ->
      {
        id = Db.int row (Db.col 0 "id");
        principle = Db.text row (Db.col 1 "principle");
        provenance = Db.text row (Db.col 2 "provenance");
      })

let line options trait =
  if options.include_provenance then
    "- **" ^ trait.principle ^ {js|** — |js} ^ trait.provenance
  else "- " ^ trait.principle

let trait_section = function [] -> "" | lines -> "\n\n## Traits\n" ^ Text.concat "\n" lines

let commitment_section db soul_id options =
  match options.commitments with
  | None -> ""
  | Some which -> Trace_list.commitments db soul_id ~only_due:(which = Due) ~now:options.now

let header (soul : Soul.t) = "# " ^ soul.name ^ "\n*" ^ soul.description ^ "*\n\n"

let render db soul_id options =
  let soul = Soul.get db soul_id in
  let traits = List.map (line options) (traits db soul_id options) in
  header soul ^ soul.essence ^ trait_section traits ^ commitment_section db soul_id options

(* {1 Markers} *)

type parts = { before : string; block : string; after : string }

let begin_of marker = "<!-- " ^ marker ^ ":begin -->"
let end_of marker = "<!-- " ^ marker ^ ":end -->"

(** What is around and between the two markers; a file without them gets them at its end. *)
let split text ~marker =
  let is_name =
    marker <> ""
    && Credential.run marker (fun code -> Credential.is_word code || code = 45) 0 = Text.length marker
  in
  if not is_name then Fault.raise_ Validation "Invalid marker name.";
  let first = begin_of marker and last = end_of marker in
  let has_more pattern at = Text.find_from text (at + Text.length pattern) pattern >= 0 in
  match (Text.index text first, Text.index text last) with
  | None, None ->
      let gap = if text = "" || Text.ends_with text "\n" then "" else "\n" in
      { before = text ^ gap ^ first; block = ""; after = last ^ "\n" }
  | Some opening, Some closing
    when closing >= opening && not (has_more first opening || has_more last closing) ->
      let start = opening + Text.length first in
      {
        before = Text.sub text 0 start;
        block = Text.sub text start (closing - start);
        after = Text.sub text closing (Text.length text - closing);
      }
  | _ -> Fault.raise_ Validation "Expected one ordered marker pair."

(* {1 Publishing} *)

type target = {
  into : string option;
  marker : string;
  budget : float option;  (** UTF-16 units that the whole file may have *)
  expected_hash : string option;  (** of the file as the caller knows it, or [none] *)
}

type rendered = {
  text : string;
  block : string;
  current : string;
  exists : bool;
  left_out : int list;  (** traits *)
  cut_off : float;  (** UTF-16 units of the essence *)
}

let unreadable path = Fault.raise_ Usage ("Cannot read file for --against: " ^ path)

let check_hash expected content =
  Option.iter
    (fun expected ->
      let hash = match content with Some text -> Sha256.hex text | None -> "none" in
      if hash <> expected then Fault.raise_ Conflict "File hash conflict.")
    expected

(** Drops the least evidenced traits and then the end of the essence until all fits. *)
let fit db soul_id options ~available =
  let soul = Soul.get db soul_id in
  let size text = float_of_int (Text.unit_count text) in
  let header = header soul and commitments = commitment_section db soul_id options in
  let traits = List.map (fun trait -> (trait.id, line options trait)) (traits db soul_id options) in
  let fixed = size header +. size soul.essence +. size commitments in
  let title = size (trait_section [ "" ]) in
  (* A line costs its line break as well; the first has none. *)
  let rec keep used = function
    | [] -> ([], [])
    | ((id, line) :: rest : (int * string) list) ->
        let used = used +. size line +. 1. in
        if fixed +. title -. 1. +. used > available then ([], id :: List.map fst rest)
        else
          let kept, dropped = keep used rest in
          (line :: kept, dropped)
  in
  let kept, dropped = keep 0. traits in
  let left_out = List.rev dropped in
  let whole = header ^ soul.essence ^ trait_section kept ^ commitments in
  if size whole <= available then (whole, left_out, 0.)
  else
    let room = Num.max 0. (available -. size header) in
    let essence = Text.first (int_of_float room) soul.essence in
    let header = if size header > available then "" else header in
    let block = header ^ essence ^ trait_section kept ^ commitments in
    if options.commitments <> None && size block > available then
      Fault.raise_ Validation "Budget cannot fit open commitments.";
    (block, left_out, size soul.essence -. room)

let prepare db soul_id options target =
  Soul.demand db soul_id;
  let into = match target.into with Some "" -> None | into -> into in
  let content =
    (* By its whole path: [-] is a file here, not standard input. *)
    match Option.map (fun path -> Host.read_file (Host.absolute path)) into with
    | None | Some Missing -> None
    | Some (Content text) -> Some text
    | Some Unreadable -> unreadable (Option.get into)
  in
  if into <> None then check_hash target.expected_hash content;
  let current = Option.value content ~default:"" in
  let parts =
    if into = None then { before = ""; block = ""; after = "" }
    else split current ~marker:target.marker
  in
  let size text = float_of_int (Text.unit_count text) in
  let available =
    match target.budget with
    | None -> Float.infinity
    | Some budget ->
        if not (Num.is_safe budget && budget >= 0.) then
          Fault.raise_ Validation "Budget must be a non-negative integer.";
        budget -. size parts.before -. size parts.after
  in
  if available < 0. then
    Fault.raise_ Validation "Budget cannot fit text outside the marker block.";
  let is_framed = into <> None in
  let block, left_out, cut_off =
    fit db soul_id options
      ~available:(if is_framed then Num.max 0. (available -. 2.) else available)
  in
  let text =
    parts.before
    ^ (if is_framed && available >= 2. then "\n" ^ block ^ "\n" else block)
    ^ parts.after
  in
  { text; block; current; exists = content <> None; left_out; cut_off }

type published = { rendered : rendered; file_hash : string; block_hash : string }

(** Writes a prompt into its file, which others see either as it was or complete. *)
let publish db soul_id options target =
  let rendered = prepare db soul_id options target in
  let into = Option.value target.into ~default:"" in
  let path = Host.absolute into in
  let folder = Host.dirname path in
  if not (Host.exists folder) then unreadable into;
  let draft = Host.join folder (".souls-" ^ Host.uuid () ^ ".tmp") in
  (match
     Host.create_file draft rendered.text (if rendered.exists then Host.mode path else 0o666);
     (* Somebody may have changed the file meanwhile. *)
     (match Host.read_file path with
     | Content text -> check_hash target.expected_hash (Some text)
     | Missing -> check_hash target.expected_hash None
     | Unreadable -> if target.expected_hash <> None then unreadable into);
     Host.rename draft path
   with
  | () -> ()
  | exception error ->
      Host.remove draft;
      Fault.rethrow error);
  let file_hash = Sha256.hex rendered.text and block_hash = Sha256.hex rendered.block in
  Db.run db
    "INSERT INTO soul_publications (soul_id,path,marker,file_hash,block_hash,created_at) VALUES (?,?,?,?,?,?)"
    [
      Db.of_int soul_id;
      Db.of_text path;
      Db.of_text target.marker;
      Db.of_text file_hash;
      Db.of_text block_hash;
      Db.of_real (Clock.now ());
    ];
  { rendered; file_hash; block_hash }

(* {1 Comparing} *)

type difference = {
  is_same : bool;
  has_markers : bool;
  added : string list;
  removed : string list;
  lines : string list;  (** both, marked with a sign *)
}

(** What a text lacks of the prompt as it would be rendered now, and has beyond it. *)
let compare db soul_id text ~marker =
  let parts = split text ~marker in
  let has_markers = Text.contains text (begin_of marker) in
  let without_last_break text =
    if Text.ends_with text "\n" then Text.sub text 0 (Text.length text - 1) else text
  in
  let old =
    if not has_markers then without_last_break text
    else
      let block = parts.block in
      without_last_break
        (if Text.starts_with block "\n" then Text.sub block 1 (Text.length block - 1) else block)
  in
  let current = render db soul_id plain in
  let lines = function "" -> [||] | text -> Array.of_list (Text.split_on "\n" text) in
  let edits = Difference.edits (lines old) (lines current) in
  {
    is_same = old = current;
    has_markers;
    added = List.filter_map (function Difference.Added line -> Some line | Removed _ -> None) edits;
    removed = List.filter_map (function Difference.Removed line -> Some line | Added _ -> None) edits;
    lines =
      List.map (function Difference.Added line -> "+" ^ line | Removed line -> "-" ^ line) edits;
  }

let compare_file db soul_id path ~marker =
  match Host.read_file path with
  | Content text -> compare db soul_id text ~marker
  | Missing | Unreadable -> unreadable path
