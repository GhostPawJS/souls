(** Time zones by name, read from the zone files of the system. *)

type rule = { month : int; week : int; day : int; second : int }

type posix = { standard : int; daylight : (int * rule * rule) option }
(** Seconds ahead of UTC, and the summer time: its offset, its start and its end *)

type t =
  | Host
  | Fixed of int  (** seconds ahead of UTC *)
  | File of { times : int array; offsets : int array; first : int; rest : posix option }

external host_seconds : (float[@unboxed]) -> (float[@unboxed])
  = "souls_no_bytecode" "souls_zone_offset"
[@@noalloc]

(* {1 Civil dates} *)

let days_from_civil year month day =
  let year = if month <= 2 then year - 1 else year in
  let era = (if year >= 0 then year else year - 399) / 400 in
  let of_era = year - (era * 400) in
  let of_year = ((153 * (month + if month > 2 then -3 else 9)) + 2) / 5 + day - 1 in
  (era * 146097) + (of_era * 365) + (of_era / 4) - (of_era / 100) + of_year - 719468

let year_of seconds =
  let days = (if seconds >= 0 then seconds else seconds - 86399) / 86400 in
  let guess = 1970 + (days * 400 / 146097) in
  if days < days_from_civil guess 1 1 then guess - 1
  else if days >= days_from_civil (guess + 1) 1 1 then guess + 1
  else guess

(* {1 The rule for all times after the last listed change, such as CET-1CEST,M3.5.0,M10.5.0/3} *)

let parse_rule text =
  let size = String.length text in
  let at = ref 0 in
  let peek () = if !at < size then text.[!at] else '\000' in
  let skip c = if peek () = c then incr at else raise Exit in
  let number () =
    let start = !at in
    while match peek () with '0' .. '9' -> true | _ -> false do incr at done;
    if !at = start then raise Exit else int_of_string (String.sub text start (!at - start))
  in
  let name () =
    if peek () = '<' then (
      at := String.index_from text !at '>' + 1)
    else while match peek () with 'A' .. 'Z' | 'a' .. 'z' -> true | _ -> false do incr at done
  in
  let time () =
    let sign = match peek () with '-' -> incr at; -1 | '+' -> incr at; 1 | _ -> 1 in
    let hours = number () in
    let part () = if peek () = ':' then (incr at; number ()) else 0 in
    let minutes = part () in
    let seconds = part () in
    sign * ((hours * 3600) + (minutes * 60) + seconds)
  in
  let rule () =
    skip ',';
    skip 'M';
    let month = number () in
    skip '.';
    let week = number () in
    skip '.';
    let day = number () in
    let second = if peek () = '/' then (incr at; time ()) else 7200 in
    { month; week; day; second }
  in
  match
    name ();
    let standard = -time () in
    if !at >= size then { standard; daylight = None }
    else (
      name ();
      let summer = if peek () = ',' then standard + 3600 else -time () in
      let start = rule () in
      let stop = rule () in
      { standard; daylight = Some (summer, start, stop) })
  with
  | parsed -> Some parsed
  | exception (Exit | Not_found | Failure _) -> None

(** When a rule applies in a year, in local seconds. *)
let moment year { month; week; day; second } =
  let first = days_from_civil year month 1 in
  let weekday = (((first + 4) mod 7) + 7) mod 7 in
  let found = first + ((day - weekday + 7) mod 7) + (7 * (week - 1)) in
  let next = if month = 12 then days_from_civil (year + 1) 1 1 else days_from_civil year (month + 1) 1 in
  ((if found >= next then found - 7 else found) * 86400) + second

let posix_offset { standard; daylight } seconds =
  match daylight with
  | None -> standard
  | Some (summer, start, stop) ->
      let year = year_of (seconds + standard) in
      let start = moment year start - standard and stop = moment year stop - summer in
      let is_summer =
        if start < stop then seconds >= start && seconds < stop else seconds >= start || seconds < stop
      in
      if is_summer then summer else standard

(* {1 Zone files} *)

let parse_file data =
  let int32 at = Int32.to_int (String.get_int32_be data at) in
  let int64 at = Int64.to_int (String.get_int64_be data at) in
  let counts at = Array.init 6 (fun index -> int32 (at + 20 + (4 * index))) in
  if String.length data < 44 || String.sub data 0 4 <> "TZif" || data.[4] < '2' then None
  else
    let body width counts =
      (counts.(3) * (width + 1)) + (counts.(4) * 6) + counts.(5) + (counts.(2) * (width + 4))
      + counts.(1) + counts.(0)
    in
    let header = 44 + body 4 (counts 0) in
    let counts = counts header in
    let start = header + 44 in
    let changes = counts.(3) in
    let kinds = start + (changes * 9) in
    let offset kind = int32 (kinds + (6 * kind)) in
    let footer = start + body 8 counts + 1 in
    Some
      (File
         {
           times = Array.init changes (fun index -> int64 (start + (8 * index)));
           offsets =
             Array.init changes (fun index -> offset (Char.code data.[start + (changes * 8) + index]));
           first = offset 0;
           rest = parse_rule (String.sub data footer (String.length data - footer - 1));
         })

let folders () =
  (match Sys.getenv_opt "TZDIR" with Some folder when folder <> "" -> [ folder ] | _ -> [])
  @ [ "/usr/share/zoneinfo"; "/usr/lib/zoneinfo"; "/share/zoneinfo"; "/etc/zoneinfo" ]

(** The file for a name in any case, part by part. *)
let locate folder name =
  let rec go path = function
    | [] -> Some path
    | part :: rest -> (
        let wanted = String.lowercase_ascii part in
        match Sys.readdir path with
        | exception Sys_error _ -> None
        | entries -> (
            match List.find_opt (fun entry -> String.lowercase_ascii entry = wanted) (Array.to_list entries) with
            | Some entry -> go (path ^ "/" ^ entry) rest
            | None -> None))
  in
  let direct = folder ^ "/" ^ name in
  if Sys.file_exists direct then Some direct else go folder (String.split_on_char '/' name)

(* Names from the early days of Java that ICU still knows. *)
let customary =
  [
    ("act", "Australia/Darwin"); ("aet", "Australia/Sydney"); ("agt", "America/Buenos_Aires");
    ("art", "Africa/Cairo"); ("ast", "America/Anchorage"); ("bet", "America/Sao_Paulo");
    ("bst", "Asia/Dhaka"); ("cat", "Africa/Maputo"); ("cnt", "America/St_Johns");
    ("cst", "America/Chicago"); ("ctt", "Asia/Shanghai"); ("eat", "Africa/Nairobi");
    ("ect", "Europe/Paris"); ("iet", "America/Indianapolis"); ("ist", "Asia/Calcutta");
    ("jst", "Asia/Tokyo"); ("mit", "Pacific/Apia"); ("net", "Asia/Yerevan");
    ("nst", "Pacific/Auckland"); ("plt", "Asia/Karachi"); ("pnt", "America/Phoenix");
    ("prt", "America/Puerto_Rico"); ("pst", "America/Los_Angeles"); ("sst", "Pacific/Guadalcanal");
    ("vst", "Asia/Saigon"); ("wet", "Europe/Lisbon"); ("cet", "Europe/Brussels");
    ("met", "Europe/Brussels"); ("eet", "Europe/Athens"); ("est", "America/Panama");
    ("mst", "America/Phoenix"); ("hst", "Pacific/Honolulu"); ("est5edt", "America/New_York");
    ("cst6cdt", "America/Chicago"); ("mst7mdt", "America/Denver"); ("pst8pdt", "America/Los_Angeles");
  ]

(* These need no files. *)
let universal =
  [
    "utc"; "gmt"; "uct"; "zulu"; "universal"; "greenwich"; "gmt0"; "gmt+0"; "gmt-0"; "etc/utc";
    "etc/gmt"; "etc/uct"; "etc/zulu"; "etc/universal"; "etc/greenwich"; "etc/gmt0"; "etc/gmt+0";
    "etc/gmt-0";
  ]

(* +05, +0530 and +05:30 *)
let fixed name =
  let digit at = match name.[at] with '0' .. '9' as c -> Char.code c - 48 | _ -> raise Exit in
  let pair at limit =
    let value = (10 * digit at) + digit (at + 1) in
    if value > limit then raise Exit else value
  in
  match
    let sign = match name.[0] with '+' -> 60 | '-' -> -60 | _ -> raise Exit in
    let hours = 60 * pair 1 23 in
    match String.length name with
    | 3 -> sign * hours
    | 5 -> sign * (hours + pair 3 59)
    | 6 when name.[3] = ':' -> sign * (hours + pair 4 59)
    | _ -> raise Exit
  with
  | seconds -> Some (Fixed seconds)
  | exception (Exit | Invalid_argument _) -> None

let is_name name =
  let part = function
    | "" | "posix" | "right" | "factory" | "localtime" | "posixrules" -> false
    | part ->
        String.for_all
          (function 'a' .. 'z' | '0' .. '9' | '_' | '-' | '+' -> true | _ -> false)
          part
  in
  List.for_all part (String.split_on_char '/' (String.lowercase_ascii name))

let load name =
  let lower = String.lowercase_ascii name in
  if List.mem lower universal then Some (Fixed 0)
  else if name = "" then None
  else if name.[0] = '+' || name.[0] = '-' then fixed name
  else if not (is_name name) then None
  else
    let file = Option.value (List.assoc_opt lower customary) ~default:name in
    List.find_map
      (fun folder ->
        match locate folder file with
        | None -> None
        | Some path -> (
            match In_channel.with_open_bin path In_channel.input_all with
            | data -> ( try parse_file data with Invalid_argument _ -> None)
            | exception Sys_error _ -> None))
      (folders ())

let host = Host

(* The last zone asked for: one program hardly uses more. *)
let latest = Atomic.make ("UTC", Some (Fixed 0))

(** The zone of this name, if there is one. *)
let named name =
  let known, zone = Atomic.get latest in
  if known = name then zone
  else
    let zone = load name in
    Atomic.set latest (name, zone);
    zone

(** Milliseconds local time is ahead of UTC at an instant. *)
let offset zone time =
  let seconds = floor (time /. 1000.) in
  match zone with
  | Host -> host_seconds seconds *. 1000.
  | Fixed ahead -> float_of_int (1000 * ahead)
  | File { times; offsets; first; rest } ->
      let at = int_of_float seconds in
      let count = Array.length times in
      let ahead =
        if count = 0 || at < times.(0) then
          match rest with Some rule when count = 0 -> posix_offset rule at | _ -> first
        else if at >= times.(count - 1) then
          match rest with Some rule -> posix_offset rule at | None -> offsets.(count - 1)
        else
          let rec search low high =
            (* times.(low) <= at < times.(high) *)
            if high - low = 1 then offsets.(low)
            else
              let middle = (low + high) / 2 in
              if times.(middle) <= at then search middle high else search low middle
          in
          search 0 (count - 1)
      in
      float_of_int (1000 * ahead)
