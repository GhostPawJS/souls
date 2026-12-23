(** Proleptic Gregorian calendar arithmetic; only the zone rules come from the platform. *)

type t = { year : int; month : int; day : int }

let day_ms = 86_400_000.

(** The furthest instant a JavaScript date reaches, either way. *)
let furthest = 8.64e15

(* Years start in March, so leap days fall at the end (Hinnant's days-from-civil). *)
let days_before { year; month; day } =
  let year = if month <= 2 then year - 1 else year in
  let era = (if year >= 0 then year else year - 399) / 400 in
  let of_era = year - (era * 400) in
  let of_year = (((153 * if month > 2 then month - 3 else month + 9) + 2) / 5) + day - 1 in
  (era * 146097) + (of_era * 365) + (of_era / 4) - (of_era / 100) + of_year - 719468

(** Midnight UTC; the day may lie outside its month. *)
let midnight date = float_of_int (days_before date) *. day_ms

(** The UTC date of an instant. *)
let of_time time =
  let shifted = int_of_float (floor (time /. day_ms)) + 719468 in
  let era = (if shifted >= 0 then shifted else shifted - 146096) / 146097 in
  let of_era = shifted - (era * 146097) in
  let year = (of_era - (of_era / 1460) + (of_era / 36524) - (of_era / 146096)) / 365 in
  let of_year = of_era - ((365 * year) + (year / 4) - (year / 100)) in
  let month = ((5 * of_year) + 2) / 153 in
  {
    year = (year + (era * 400) + if month >= 10 then 1 else 0);
    month = (if month < 10 then month + 3 else month - 9);
    day = of_year - (((153 * month) + 2) / 5) + 1;
  }

let is_real date = of_time (midnight date) = date
let is_time value = value >= -.furthest && value <= furthest

let pad width number =
  let digits = string_of_int number in
  Text.concat "" (List.init (max 0 (width - Text.length digits)) (fun _ -> "0")) ^ digits

(** JavaScript's [toISOString]. *)
let to_iso time =
  if not (is_time time) then Fault.range "Invalid time value"
  else
    let { year; month; day } = of_time time in
    let rest = int_of_float (time -. Num.unfused (floor (time /. day_ms) *. day_ms)) in
    let part size limit = rest / size mod limit in
    (if year >= 0 && year <= 9999 then pad 4 year
     else (if year < 0 then "-" else "+") ^ pad 6 (abs year))
    ^ "-" ^ pad 2 month ^ "-" ^ pad 2 day ^ "T"
    ^ pad 2 (part 3_600_000 24)
    ^ ":"
    ^ pad 2 (part 60_000 60)
    ^ ":"
    ^ pad 2 (part 1000 60)
    ^ "." ^ pad 3 (part 1 1000) ^ "Z"

(** The date on the wall of a zone. *)
let local zone time = of_time (time +. Zone.offset zone time)

(** The instant at which clocks in a zone show what [wall] shows in UTC: found in at most four
    corrections, which settles gaps and repeated hours as ever. *)
let of_wall zone wall =
  let rec correct left time =
    if left = 0 then time
    else
      let shown = (floor (time /. 1000.) *. 1000.) +. Zone.offset zone time in
      let { year; _ } = of_time shown in
      (* Zones have only ever counted for years of four digits. *)
      if year < 1000 || year > 9999 then time
      else
        let correction = wall -. (shown +. Float.rem wall 1000.) in
        if correction = 0. then time else correct (left - 1) (time +. correction)
  in
  correct 4 wall
