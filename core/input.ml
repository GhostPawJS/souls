(** Reads the options that callers give as JSON: tools, the command line and the npm package. *)

let get = Json.get

(** An optional field for which [null] is as good as nothing. Only right where that asks for a
    default, never where it would widen what is found or hide that something is missing. *)
let field name decode input =
  let value = get input name in
  if Json.is_nullish value then None else Some (decode value)

(** A field that anything falsy leaves out, as in [wants_it && "open"]. *)
let chosen name decode input =
  let value = get input name in
  if Json.is_truthy value then Some (decode value) else None

(** A field that [null] does not leave out, but gives a wrong value: a filter that nothing passes, or
    a text that is refused. *)
let strict_field name decode input =
  let value = get input name in
  if Json.is_undefined value then None else Some (decode value)

let text name input = field name Json.to_text input

(* What a trace is told must be text: anything else counts as blank, which is refused. *)
let words value = if Json.is_text value then Json.to_text value else ""
let said name input = strict_field name words input

let number name input = field name Json.to_number input
let int name input = field name Json.to_int input
let flag name input = field name Json.is_truthy input
let is_set name input = Json.is_truthy (get input name)

(** The number of something to look for. In JavaScript [null] stays what it is, and finds nothing. *)
let wanted name input = strict_field name Json.to_int input

(** The values of a field that has to be a list. *)
let listed value name =
  if Json.is_array value then Json.items value
  else Fault.raise_ Validation (name ^ " must be a list")

(** An optional list. Anything else is refused, as a filter that is ignored would find too much. *)
let items name input =
  let value = get input name in
  if Json.is_nullish value then [] else listed value name

let texts name input = List.map Json.to_text (items name input)
let ints name input = List.map Json.to_int (items name input)
let the_ints name input = List.map Json.to_int (listed (get input name) name)
let the_text name input = Option.value (text name input) ~default:""
let the_number name input ~default = Option.value (number name input) ~default
let the_id name input = Json.to_int (get input name)
let now input = match number "now" input with Some now -> now | None -> Clock.now ()

(** A field that may be left alone, cleared or set. *)
let edit name decode input ~keep ~set =
  let value = get input name in
  if Json.is_undefined value then keep
  else set (if Json.is_null value then None else Some (decode value))

(* {1 Souls} *)

let soul input : Soul.input =
  {
    name = the_text "name" input;
    essence = the_text "essence" input;
    description = the_text "description" input;
    slug = text "slug" input;
    external_id = text "externalId" input;
  }

let readiness input : Readiness.options =
  let default = Readiness.defaults in
  {
    readiness = text "readiness" input;
    min_cluster_size = the_number "minClusterSize" input ~default:default.min_cluster_size;
    min_source_diversity =
      the_number "minSourceDiversity" input ~default:default.min_source_diversity;
    min_spread_days = the_number "minSpreadDays" input ~default:default.min_spread_days;
    threshold = the_number "crystallizationThreshold" input ~default:default.threshold;
    cluster_threshold = the_number "clusterThreshold" input ~default:default.cluster_threshold;
    expiry_days = the_number "shardExpiryDays" input ~default:default.expiry_days;
    now = number "now" input;
  }

let evidence input : Refine.evidence =
  {
    shard_ids = ints "shardIds" input;
    operator = text "operator" input;
    reason = text "reason" input;
    strict = flag "strict" input;
    check = readiness input;
  }

(* Naming a field clears it even when its value is missing. *)
let clearable name input =
  if Json.offers input name then Refine.Set (text name input) else Refine.Keep

let changes input : Refine.changes =
  {
    name = said "name" input;
    essence = said "essence" input;
    description = said "description" input;
    slug = clearable "slug" input;
    external_id = clearable "externalId" input;
  }

let plan input : Level.plan =
  let group input : Level.group =
    {
      sources = the_ints "sourceTraitIds" input;
      principle = the_text "mergedPrinciple" input;
      provenance = the_text "mergedProvenance" input;
    }
  in
  {
    essence = the_text "newEssence" input;
    consolidations = List.map group (listed (get input "consolidations") "consolidations");
    promoted = the_ints "promotedTraitIds" input;
    carried = the_ints "carriedTraitIds" input;
  }

(* {1 Shards} *)

let filter = function
  | "pending" -> Some Shard.Pending
  | "sealed" -> Some Sealed
  | "faded" -> Some Faded
  | "all" -> Some All
  | _ -> None

let shards input : Shard.options =
  {
    status = Option.bind (text "status" input) filter;
    soul_id = wanted "soulId" input;
    source = strict_field "source" Json.to_text input;
    tags = texts "tags" input;
    expiry_days = strict_field "shardExpiryDays" Json.to_number input;
    limit = the_number "limit" input ~default:Shard.any.limit;
    offset = the_number "offset" input ~default:Shard.any.offset;
  }

(* What is neither number nor text becomes a time that everyone refuses. *)
let moment value =
  if Json.is_number value then Moment.At (Json.to_number value)
  else if Json.is_text value then Said (Json.to_text value)
  else At Float.nan

let shard input : Drop.input =
  {
    content = the_text "content" input;
    source = the_text "source" input;
    soul_ids = ints "soulIds" input;
    tags = texts "tags" input;
    is_sealed = is_set "sealed" input;
    occurred_at = strict_field "occurredAt" moment input;
    tz = text "tz" input;
    idempotency_key = text "idempotencyKey" input;
    ref_ = text "ref" input;
    trace_ids = ints "traceIds" input;
    now = number "now" input;
  }

let report input : Evidence.options =
  let default = Evidence.defaults in
  {
    query = chosen "query" Json.to_text input;
    tags = texts "tags" input;
    expiry_days = strict_field "shardExpiryDays" Json.to_number input;
    stale_days = number "staleDays" input;
    cluster_threshold = number "clusterThreshold" input;
    negations =
      Option.value ~default:default.negations
        (strict_field "negationWords"
           (fun value -> List.map Json.to_text (listed value "negationWords"))
           input);
    shown_members = the_number "maxMembersPerCluster" input ~default:default.shown_members;
    is_full = is_set "full" input;
  }

(* {1 Prompts} *)

let prompt input : Publication.options =
  {
    order = (if text "order" input = Some "density" then Density else Citations);
    include_provenance = is_set "includeProvenance" input;
    commitments =
      chosen "traces"
        (fun value : Publication.commitments -> if words value = "due" then Due else Open)
        input;
    now = number "now" input;
  }

let marker value =
  if Json.is_undefined value then "souls" else if Json.is_null value then "null" else words value

let target input : Publication.target =
  {
    into = chosen "into" Json.to_text input;
    marker = marker (get input "marker");
    budget =
      strict_field "budget"
        (fun value -> if Json.is_number value then Json.to_number value else Float.nan)
        input;
    expected_hash = strict_field "expectHash" words input;
  }

(* {1 Traces} *)

let context input : Moment.context = { now = strict_field "now" moment input; tz = text "tz" input }

let role value =
  let is_code code = Json.is_number value && Json.to_number value = float_of_int code in
  let is name code = is_code code || (Json.is_text value && Json.to_text value = name) in
  if is "owner" 0 then Trace.Owner
  else if is "counterpart" 1 then Counterpart
  else if is "subject" 2 then Subject
  else Fault.raise_ Validation "role must be owner|counterpart|subject or 0|1|2"

(* What is neither is refused when it is about to be settled. *)
let outcome = function "done" -> Trace.Done | "dropped" -> Dropped | _ -> Open

(** What [input] leaves out is taken from the object [around] it. *)
let settlement ?around input : Trace_change.settlement =
  let either read = match read input with None -> Option.bind around read | given -> given in
  {
    state = outcome (the_text "as" input);
    reason = Option.value (either (said "reason")) ~default:"";
    at = either (strict_field "at" moment);
  }

let trace ?(soul = "soulId") input : Trace_change.input =
  {
    text = words (get input "text");
    souls =
      List.map (fun link -> (the_id soul link, role (get link "role"))) (Json.items (get input "souls"));
    tags = texts "tags" input;
    weight = number "weight" input;
    created_at = strict_field "createdAt" moment input;
    updated_at = strict_field "updatedAt" moment input;
    due_at = field "dueAt" moment input;
    supersedes = int "supersedes" input;
    merged_from = ints "mergedFrom" input;
    reason = said "reason" input;
    settlement = chosen "settle" (settlement ~around:input) input;
    is_import = is_set "import" input;
  }

let revision input : Trace_change.revision =
  let edit name decode =
    edit name decode input ~keep:Trace_change.Keep ~set:(fun value -> Set value)
  in
  {
    text = said "text" input;
    due_at = edit "dueAt" moment;
    weight = edit "weight" Json.to_number;
    supersedes = edit "supersedes" Json.to_int;
    merged_from =
      strict_field "mergedFrom"
        (fun value -> List.map Json.to_int (listed value "mergedFrom"))
        input;
    reason = words (get input "reason");
  }

let tag value =
  if Json.is_text value then Json.to_text value else Fault.raise_ Validation "tag must be a text"

let traces ?(has_state = true) input : Trace_list.options =
  {
    context = context input;
    soul_id = wanted "soulId" input;
    role = strict_field "role" role input;
    state =
      (if has_state then strict_field "state" (fun name -> Trace.state (words name)) input else None);
    tag = strict_field "tag" tag input;
    tag_prefix = text "tagPrefix" input;
    tags = texts "tags" input;
    exclude_tags = texts "excludeTags" input;
    due_before = strict_field "dueBefore" moment input;
    text = strict_field "query" Json.to_text input;
    include_superseded = is_set "includeSuperseded" input;
    include_retired = is_set "includeRetired" input;
    limit = number "limit" input;
    offset = the_number "offset" input ~default:0.;
    all = is_set "all" input;
  }

(** A window of time in milliseconds: a number, or a text such as [3d] or [12h]. *)
let within input =
  field "within"
    (fun value ->
      if Json.is_number value then Json.to_number value
      else
        let text = Json.to_text value in
        let size = Text.length text - 1 in
        let digits = Text.sub text 0 (max 0 size) in
        let is_plain =
          match Text.index digits "." with
          | None -> Text.is_digits digits
          | Some at ->
              Text.is_digits (Text.sub digits 0 at)
              && Text.is_digits (Text.sub digits (at + 1) (size - at - 1))
        in
        let is unit = Text.ends_with text unit in
        if not (is_plain && (is "d" || is "h")) then
          Fault.raise_ Validation "within must be a duration such as 3d or 12h";
        Num.of_text digits *. if is "d" then 86400000. else 3600000.)
    input

(** What asks for due traces, which are always open; complains about the present and the page before
    the window. *)
let due input =
  let options = traces input ~has_state:false in
  ignore (Moment.now options.context);
  Trace_list.check_bounds (Option.value options.limit ~default:0.) options.offset;
  (options, within input)

let roll db id input =
  let settlement : Trace_change.settlement =
    {
      state = Option.fold (text "as" input) ~none:Trace.Done ~some:outcome;
      reason = Option.value (field "reason" words input) ~default:"rolled forward";
      at = strict_field "at" moment input;
    }
  in
  let own = List.filter (fun (name, _) -> name <> "souls" && name <> "supersedes") (Json.fields input) in
  let next = { (trace (Json.record own)) with due_at = field "nextDue" moment input } in
  Trace_change.roll db id settlement next (context input) ?text:(field "text" words input)
