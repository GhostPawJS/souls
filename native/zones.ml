(* A kind of time: seconds ahead of UTC and the British abbreviation, empty where there is none. *)
type kind = { ahead : int; abbreviation : string }

(* A change on the first [weekday] of a month from [day] on, [seconds] after that midnight in UTC. *)
type rule = { month : int; day : int; weekday : int; seconds : int; next : kind }

type t = {
  first : kind;
  starts : int array;  (** seconds since 1970, ascending *)
  kinds : kind array;  (** what begins at the start of the same index *)
  rules : (int * rule * rule) option;  (** a year, and the two changes of each year from it on *)
}

let day = 86_400

(* {1 Calendar} *)

let floor_div a b = if a >= 0 then a / b else ((a + 1) / b) - 1

(* Years start in March, so leap days fall at the end (Hinnant's days-from-civil). *)
let days_before year month day =
  let year = if month <= 2 then year - 1 else year in
  let era = floor_div year 400 in
  let of_era = year - (era * 400) in
  let of_year = (((153 * if month > 2 then month - 3 else month + 9) + 2) / 5) + day - 1 in
  (era * 146097) + (of_era * 365) + (of_era / 4) - (of_era / 100) + of_year - 719468

let year_of seconds =
  let guess = 1970 + floor_div (floor_div seconds day * 400) 146097 in
  if seconds < days_before guess 1 1 * day then guess - 1
  else if seconds >= days_before (guess + 1) 1 1 * day then guess + 1
  else guess

(** When a rule applies in a year. *)
let moment year rule =
  let first = days_before year rule.month rule.day in
  (* 1970 began on a Thursday. *)
  let weekday = first + 4 - (floor_div (first + 4) 7 * 7) in
  ((first + ((rule.weekday - weekday + 7) mod 7)) * day) + rule.seconds

(* {1 Unpacking} *)

let epoch = days_before 1800 1 1 * day
let parts separator text = if text = "" then [] else String.split_on_char separator text

let base36 text =
  let digit c = Char.code c - if c <= '9' then 48 else 87 in
  String.fold_left (fun value c -> (value * 36) + digit c) 0 text

let unpack text =
  let types, steps, rules =
    match String.split_on_char '|' text with
    | [ types; steps; rules ] -> (types, steps, rules)
    | _ -> invalid_arg "Zones_data"
  in
  let kind text =
    match String.index_opt text ' ' with
    | None -> { ahead = int_of_string text; abbreviation = "" }
    | Some at ->
        {
          ahead = int_of_string (String.sub text 0 at);
          abbreviation = String.sub text (at + 1) (String.length text - at - 1);
        }
  in
  let types = Array.of_list (List.map kind (parts ',' types)) in
  let steps =
    Array.of_list
      (List.map
         (fun step ->
           let at = String.index step ' ' in
           ( base36 (String.sub step 0 at),
             types.(int_of_string (String.sub step (at + 1) (String.length step - at - 1))) ))
         (parts ',' steps))
  in
  let last = ref epoch in
  let starts =
    Array.map
      (fun (delta, _) ->
        last := !last + delta;
        !last)
      steps
  in
  let rule text =
    match List.map int_of_string (parts ' ' text) with
    | [ month; day; weekday; seconds; next ] -> { month; day; weekday; seconds; next = types.(next) }
    | _ -> invalid_arg "Zones_data"
  in
  {
    first = types.(0);
    starts;
    kinds = Array.map snd steps;
    rules = (match parts ',' rules with [ year; a; b ] -> Some (int_of_string year, rule a, rule b) | _ -> None);
  }

(* Two domains may unpack the same zone at once, with the same result. *)
let unpacked : t option array = Array.make (Array.length Zones_data.zones) None

let zone index =
  match unpacked.(index) with
  | Some zone -> zone
  | None ->
      let zone = unpack Zones_data.zones.(index) in
      unpacked.(index) <- Some zone;
      zone

(* {1 Names} *)

let named name =
  let names = Zones_data.names and wanted = String.lowercase_ascii name in
  let rec search low high =
    if low >= high then None
    else
      let middle = (low + high) / 2 in
      let known, index = names.(middle) in
      match String.compare wanted (String.lowercase_ascii known) with
      | 0 -> Some (zone index)
      | order when order < 0 -> search low middle
      | _ -> search (middle + 1) high
  in
  search 0 (Array.length names)

(** [+HH], [+HHMM] or [+HH:MM]; the sign may be a real minus. *)
let fixed text =
  let after sign = String.sub text (String.length sign) (String.length text - String.length sign) in
  let signed =
    if String.starts_with ~prefix:"+" text then Some (1, after "+")
    else if String.starts_with ~prefix:"-" text then Some (-1, after "-")
    else if String.starts_with ~prefix:"\u{2212}" text then Some (-1, after "\u{2212}")
    else None
  in
  let number digits limit =
    match (digits.[0], digits.[1]) with
    | ('0' .. '9' as tens), ('0' .. '9' as ones) ->
        let value = (10 * (Char.code tens - 48)) + Char.code ones - 48 in
        if value < limit then Some value else None
    | _ -> None
  in
  let time sign hours minutes =
    match (number hours 24, number minutes 60) with
    | Some 0, Some 0 -> named "Etc/Greenwich"
    | Some hours, Some minutes ->
        let first = { ahead = sign * ((hours * 3600) + (minutes * 60)); abbreviation = "" } in
        Some { first; starts = [||]; kinds = [||]; rules = None }
    | _ -> None
  in
  match signed with
  | None -> None
  | Some (sign, digits) -> (
      match String.length digits with
      | 2 -> time sign digits "00"
      | 4 -> time sign (String.sub digits 0 2) (String.sub digits 2 2)
      | 5 when digits.[2] = ':' -> time sign (String.sub digits 0 2) (String.sub digits 3 2)
      | _ -> None)

let find name = match named name with None -> fixed name | known -> known

(* {1 Times} *)

let kind_at zone time =
  let seconds = int_of_float (floor (time /. 1000.)) in
  let count = Array.length zone.starts in
  (* How many changes have happened: the first [low] have, those from [high] on have not. *)
  let rec passed low high =
    if low >= high then low
    else
      let middle = (low + high) / 2 in
      if zone.starts.(middle) <= seconds then passed (middle + 1) high else passed low middle
  in
  let listed () = match passed 0 count with 0 -> zone.first | at -> zone.kinds.(at - 1) in
  match zone.rules with
  | Some (since, spring, autumn) when seconds >= moment since spring ->
      let year = year_of seconds in
      if seconds >= moment year autumn then autumn.next
      else if seconds >= moment year spring then spring.next
      else autumn.next
  | _ -> listed ()

let offset zone time = float_of_int ((kind_at zone time).ahead * 1000)

(* 9999-12-31 23:59 UTC, when ICU's list of names ends; "UTC" and "BST" are not taken from there. *)
let last_name = 253_402_300_740_000.

let label zone time =
  match kind_at zone time with
  | { abbreviation; _ } when abbreviation <> "" && (time < last_name || abbreviation = "UTC" || abbreviation = "BST") ->
      abbreviation
  | { ahead = 0; _ } -> "GMT+0"
  | { ahead; _ } ->
      let size = abs ahead in
      let hours = size / 3600 and minutes = size / 60 mod 60 and seconds = size mod 60 in
      Printf.sprintf "GMT%c%d%s%s"
        (if ahead < 0 then '-' else '+')
        hours
        (if minutes > 0 || seconds > 0 then Printf.sprintf ":%02d" minutes else "")
        (if seconds > 0 then Printf.sprintf ":%02d" seconds else "")
