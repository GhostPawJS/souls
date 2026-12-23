(** Points in time as people write them: dates, date-times, days from now, milliseconds. *)

type t = At of float | Said of string

let forms =
  "epoch milliseconds integer (>= 1e12), ISO datetime (Z/offset or tz, TZ, host zone), \
   YYYY-MM-DD, DD.MM.YYYY, today, tomorrow, yesterday, +Nd/-Nd or +Nh/-Nh"

let max_safe = 9007199254740991.
let invalid message = Fault.raise_ Validation message
let fail field = invalid (field ^ ": expected timestamp: " ^ forms)

(* {1 Patterns} *)

let is_digit text index =
  let code = Text.code text index in
  code >= 48 && code <= 57

(** [matches "dddd-dd-dd" text]: [d] stands for a digit, everything else for itself. *)
let matches pattern text =
  Text.length pattern = Text.length text
  &&
  let rec check index =
    index = Text.length text
    || (if Text.code pattern index = 100 then is_digit text index
        else Text.code pattern index = Text.code text index)
       && check (index + 1)
  in
  check 0

let opens pattern text =
  Text.length text >= Text.length pattern && matches pattern (Text.sub text 0 (Text.length pattern))

let drop count text = Text.sub text count (Text.length text - count)
let number text start length = int_of_float (Num.of_text (Text.sub text start length))

(** [+3d] or [-12h]: a signed count before the unit. *)
let count text unit =
  let size = Text.length text in
  if
    size > 2 && Text.ends_with text unit
    && (Text.starts_with text "+" || Text.starts_with text "-")
    && Text.is_digits (Text.sub text 1 (size - 2))
  then Some (Num.of_text (Text.sub text 0 (size - 1)))
  else None

let date text : Calendar.t option =
  let read year month day : Calendar.t option =
    let date : Calendar.t =
      { year = number text year 4; month = number text month 2; day = number text day 2 }
    in
    if date.month >= 1 && date.month <= 12 && Calendar.is_real date then Some date else None
  in
  if opens "dddd-dd-dd" text then read 0 5 8
  else if matches "dd.dd.dddd" text then read 6 3 0
  else None

(* {1 Reading} *)

type read = Instant of float | Day of Calendar.t  (** a whole day, wherever it is *)

(* What follows the minutes: seconds and up to three digits of their fraction. *)
let seconds text =
  let size = Text.length text in
  if size = 0 then Some 0.
  else if size = 3 && matches ":dd" text then Some (Num.of_text (drop 1 text) *. 1000.)
  else if size > 4 && size <= 7 && opens ":dd." text && Text.is_digits (drop 4 text) then
    let fraction = Text.sub (drop 4 text ^ "00") 0 3 in
    Some ((Num.of_text (Text.sub text 1 2) *. 1000.) +. Num.of_text fraction)
  else None

(** The day and the time in it, in milliseconds. *)
let clock text =
  if not (opens "dddd-dd-ddTdd:dd" text) then None
  else
    match (date text, seconds (drop 16 text)) with
    | Some date, Some rest ->
        let hours = number text 11 2 and minutes = number text 14 2 in
        let time = float_of_int ((hours * 60) + minutes) *. 60_000. in
        let is_midnight = hours = 24 && minutes = 0 && rest = 0. in
        if (hours < 24 || is_midnight) && minutes < 60 && rest < 60_000. then
          Some (date, time +. rest, is_midnight)
        else None
    | _ -> None

let zone_start text =
  let size = Text.length text in
  if Text.ends_with text "Z" then Some (size - 1)
  else if size > 6 then
    let last = drop (size - 6) text in
    if matches "+dd:dd" last || matches "-dd:dd" last then Some (size - 6) else None
  else None

(** Digits after the third of a fraction of a second are cut off. *)
let shorten text zone =
  match Text.index text "." with
  | Some dot when dot + 4 < zone && Text.is_digits (Text.sub text (dot + 1) (zone - dot - 1)) ->
      Text.sub text 0 (dot + 4) ^ drop zone text
  | _ -> text

let zoned field text =
  match zone_start text with
  | None -> fail field
  | Some zone -> (
      let text = shorten text zone in
      let zone = Option.get (zone_start text) in
      let hours, minutes, sign =
        if Text.ends_with text "Z" then (0, 0, 1.)
        else
          ( number text (zone + 1) 2,
            number text (zone + 4) 2,
            if Text.code text zone = 45 then -1. else 1. )
      in
      match clock (Text.sub text 0 zone) with
      | Some (date, time, _) when hours < 24 && minutes < 60 ->
          Calendar.midnight date +. time
          -. (sign *. float_of_int ((hours * 60) + minutes) *. 60_000.)
      | _ -> fail field)

(** The zone that dates without one belong to: the named one, [TZ], or that of the system. *)
let zone_name tz = match tz with Some _ -> tz | None -> Host.env "TZ"

let zone ~field ~now ~tz =
  let complain () = invalid (field ^ ": invalid time zone; expected IANA tz and " ^ forms) in
  match zone_name tz with
  | _ when not (Calendar.is_time now) -> complain ()
  | None -> Zone.host ()
  | Some name -> ( match Zone.named name with Some zone -> zone | None -> complain ())

let read value ~field ~now ~tz =
  let zone = zone ~field ~now ~tz in
  let instant time =
    if Num.is_integer time && Num.max time (-.time) <= max_safe && Calendar.is_time time then
      Instant time
    else fail field
  in
  let epoch time =
    if time < 1e12 then
      invalid
        (field ^ ": epoch milliseconds (>= 1e12) expected, not seconds; accepted forms: " ^ forms
       ^ ".")
    else instant time
  in
  let day offset =
    let today = Calendar.local zone now in
    let time = Calendar.midnight today +. (offset *. Calendar.day_ms) in
    let date = Calendar.of_time (if Calendar.is_time time then time else 0.) in
    if Calendar.is_time time && date.year >= 0 && date.year <= 9999 then Day date else fail field
  in
  let read =
    match value with
    | At time -> epoch time
    | Said text -> (
        let text = Text.trim text in
        let digits = if Text.starts_with text "-" then drop 1 text else text in
        if Text.is_digits digits then epoch (Num.of_text text)
        else
          match (text, count text "h", count text "d") with
          | _, Some hours, _ -> instant (now +. Num.unfused (hours *. 3_600_000.))
          | "today", _, _ -> day 0.
          | "tomorrow", _, _ -> day 1.
          | "yesterday", _, _ -> day (-1.)
          | _, _, Some days -> day days
          | _ -> (
              let is_day = matches "dddd-dd-dd" text || matches "dd.dd.dddd" text in
              match date text with
              | Some date when is_day -> Day date
              | _ when is_day -> fail field
              | _ ->
                  let text =
                    if not (opens "dddd-dd-dd dd:dd" text) then text
                    else
                      let text = Text.sub text 0 10 ^ "T" ^ drop 11 text in
                      if zone_start text = None then text ^ "Z" else text
                  in
                  if zone_start text = None then
                    match clock text with
                    | Some (date, time, false) ->
                        Instant (Calendar.of_wall zone (Calendar.midnight date +. time))
                    | _ -> fail field
                  else Instant (zoned field text)))
  in
  (zone, read)

(** An instant; a bare day stands for its first moment in UTC. *)
let in_utc value ~field ~now ~tz =
  match read value ~field ~now ~tz with
  | _, Instant time -> time
  | _, Day date -> Calendar.midnight date

(* {1 Traces} *)

type context = { now : t option; tz : string option }
(** What a call says about the present *)

(** An instant; a bare day stands for its first moment in the zone, or as a due date for its last. *)
let rec resolve value ~field context =
  if value = Said "now" then present context ~unless:(Said "now")
  else
    let now = match context.now with Some (At now) -> now | _ -> Clock.now () in
    match read value ~field ~now ~tz:context.tz with
    | _, Instant time -> time
    | zone, Day date ->
        if field <> "dueAt" then Calendar.of_wall zone (Calendar.midnight date)
        else
          let next = Calendar.midnight date +. Calendar.day_ms in
          if date.year = 9999 && date.month = 12 && date.day = 31 then
            Fault.other "Invalid time value"
          else Calendar.of_wall zone next -. 1.

and present ?unless context =
  match context.now with
  | None -> Clock.now ()
  | now when now = unless -> Clock.now ()
  | Some now -> resolve now ~field:"now" { now = None; tz = context.tz }

(** The moment a call takes for the present. *)
let now context = present context

(** Complains about an unknown zone where no time is read that would. *)
let check_zone context ~field =
  let now = match context.now with Some (At now) -> now | _ -> Clock.now () in
  ignore (zone ~field ~now ~tz:context.tz)
