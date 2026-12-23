(** Time zones by name, and the one of this process. *)

type t =
  | Known of Zones.t
  | System  (** rules like [EST5EDT,M3.2.0,M11.1.0] are left to the system *)

external system_seconds : (float[@unboxed]) -> (float[@unboxed])
  = "souls_no_bytecode" "souls_zone_offset"
[@@noalloc]

external real_path : string -> string = "souls_realpath"

let named name = Option.map (fun zone -> Known zone) (Zones.find name)

(** The IANA name in the path of a zone file. *)
let of_path path =
  let folder = "zoneinfo/" in
  Option.map
    (fun at ->
      let start = at + String.length folder in
      String.sub path start (String.length path - start))
    (Text.index path folder)

let find_host () =
  match Sys.getenv_opt "TZ" with
  | None ->
      let path = match real_path "/etc/localtime" with path -> path | exception error when Fault.is_own error -> "" in
      Option.bind (of_path path) named
  | Some name ->
      let name =
        if String.starts_with ~prefix:":" name then String.sub name 1 (String.length name - 1)
        else name
      in
      named (Option.value (of_path name) ~default:name)

let found = Atomic.make None

(** The zone of this process. *)
let host () =
  match Atomic.get found with
  | Some zone -> zone
  | None ->
      let zone = Option.value (find_host ()) ~default:System in
      Atomic.set found (Some zone);
      zone

(** Milliseconds local time is ahead of UTC at an instant. *)
let offset zone time =
  match zone with
  | Known zone -> Zones.offset zone time
  | System -> system_seconds (floor (time /. 1000.)) *. 1000.
