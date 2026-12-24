(** The process environment of the command line and the MCP server. *)

type build = { variant : string; target : string }

(** Gives standard streams that are closed a place to go. For programs, before anything else. *)
external fill_streams : unit -> unit = "souls_fill_streams" [@@noalloc]

external isatty : int -> bool = "souls_isatty" [@@noalloc]
external user_home : unit -> string = "souls_user_home"

external kind : string -> int = "souls_file_kind" [@@noalloc]
external mkdir : string -> string = "souls_mkdir"

(** Writes everything, waiting for a slow reader; answers the system's complaint or "". *)
external write : int -> string -> string = "souls_write"

(** Waits for input and fills the start of the buffer; 0 at the end. *)
external read : int -> bytes -> int = "souls_read"

(** The permissions of a file, or -1 if there is none. *)
external mode : string -> int = "souls_file_mode" [@@noalloc]

(** Writes a file that must not exist yet. *)
external write_new : string -> string -> int -> unit = "souls_create_file"

(** Creates a file with a text and permissions. Half an emoji becomes a replacement character, as
    in Node.js. *)
let create_file path text mode = write_new path (Unicode.well_formed text) mode

external rename : string -> string -> unit = "souls_rename"
external random : int -> string = "souls_random"

(* The stubs raise errors that this module registers. *)
let _ : exn -> string = Fault.message

let build () = { variant = "binary"; target = Target.name }
let env name = Option.map Unicode.of_bytes (Sys.getenv_opt name)
let argv () = List.map Unicode.of_bytes (List.tl (Array.to_list Sys.argv))
let exists path = kind path > 0
let is_directory path = kind path = 2

(* {1 Streams} *)

let pending = Buffer.create 4096
let complaint = ref ""

(** Sends what was printed. Failures are kept for {!finish}: there is nobody to tell before. *)
let flush () =
  let text = Buffer.contents pending in
  Buffer.clear pending;
  if text <> "" && !complaint = "" then complaint := write 1 text

let out text = Buffer.add_string pending (Unicode.well_formed text)

let err text =
  flush ();
  ignore (write 2 (Unicode.well_formed text))

(** Whether output can no longer be written. *)
let is_mute () = !complaint <> ""

(** The exit code: that of the command, unless its output got lost. *)
let finish code =
  flush ();
  match !complaint with
  | "" -> code
  (* A reader such as [head] leaves when it has enough, which is no failure. *)
  | "Broken pipe" -> 0
  | complaint ->
      err ("Cannot write output: " ^ complaint ^ "\n");
      if code = 0 then 1 else code

let stdin_is_tty () = isatty 0
let stdout_is_tty () = isatty 1

let chunk = Bytes.create 65536
let start = ref 0
let stop = ref 0

(** Appends input to [into] up to a line break, or all of it; [false] at the end of input. *)
let rec collect into ~line =
  if !start = !stop then (
    start := 0;
    stop := read 0 chunk);
  if !stop = 0 then false
  else
    match if line then Bytes.index_from_opt chunk !start '\n' else None with
    | Some at when at < !stop ->
        Buffer.add_subbytes into chunk !start (at - !start);
        start := at + 1;
        true
    | _ ->
        Buffer.add_subbytes into chunk !start (!stop - !start);
        start := !stop;
        collect into ~line

let read_stdin () =
  let text = Buffer.create 4096 in
  ignore (collect text ~line:false);
  Unicode.of_bytes (Buffer.contents text)

(** The next line of standard input without its line break. *)
let read_line () =
  let line = Buffer.create 256 in
  if collect line ~line:true || Buffer.length line > 0 then
    Some (Unicode.of_bytes (Buffer.contents line))
  else None

type content = Content of string | Missing | Unreadable

(** Reads a file, or standard input for [-]. *)
let read_file path =
  if path = "-" then Content (read_stdin ())
  else
    match kind path with
    | 0 -> Missing
    (* A loop of links, or a folder that is closed or none: something is there. *)
    | -1 | 2 -> Unreadable
    | _ -> (
        match In_channel.with_open_bin path In_channel.input_all with
        | text -> Content (Unicode.of_bytes text)
        | exception Sys_error _ -> Unreadable)

let remove path = try Sys.remove path with Sys_error _ -> ()

(** A random UUID, version 4. *)
let uuid () =
  let digits =
    List.init 16 (fun at ->
        let byte = Char.code (random 16).[at] in
        Printf.sprintf "%02x"
          (if at = 6 then byte land 0x0f lor 0x40 else if at = 8 then byte land 0x3f lor 0x80 else byte))
  in
  let part from count = String.concat "" (List.filteri (fun at _ -> at >= from && at < from + count) digits) in
  String.concat "-" [ part 0 4; part 4 2; part 6 2; part 8 2; part 10 6 ]

(* {1 Paths} *)

let normalize path =
  let absolute = String.starts_with ~prefix:"/" path in
  let add parts = function
    | "" | "." -> parts
    | ".." -> (
        match parts with
        | [] when absolute -> []
        | [] | ".." :: _ -> ".." :: parts
        | _ :: rest -> rest)
    | part -> part :: parts
  in
  let joined = String.concat "/" (List.rev (List.fold_left add [] (String.split_on_char '/' path))) in
  if absolute then "/" ^ joined else if joined = "" then "." else joined

let home () = match env "HOME" with Some home -> home | None -> user_home ()
let join base path = normalize (if base = "" then path else base ^ "/" ^ path)

let absolute path =
  normalize (if String.starts_with ~prefix:"/" path then path else Sys.getcwd () ^ "/" ^ path)

let dirname path =
  let rec trim at = if at > 1 && path.[at - 1] = '/' then trim (at - 1) else at in
  let size = trim (String.length path) in
  match String.rindex_from_opt path (size - 1) '/' with
  | None | (exception Invalid_argument _) -> "."
  | Some 0 -> "/"
  | Some at -> String.sub path 0 (trim at)

(** Creates missing directories; returns the system's error code on failure. *)
let rec make_directory path =
  (* Whatever went wrong, another process may have created it meanwhile. *)
  let attempt () = match mkdir path with "" -> None | _ when kind path = 2 -> None | code -> Some code in
  (* The system would stop reading at the NUL; Node has this code for it. *)
  match if String.contains path '\000' then Some "ERR_INVALID_ARG_VALUE" else attempt () with
  | Some "ENOENT" when dirname path <> path -> (
      match make_directory (dirname path) with None -> attempt () | failure -> failure)
  | outcome -> outcome

(** The path that a [file:] URL names. *)
let path_of_url url =
  let rest = String.sub url 5 (String.length url - 5) in
  let until stop text = match String.index_opt text stop with Some at -> String.sub text 0 at | None -> text in
  let rest = until '?' (until '#' rest) in
  let host, path =
    if String.starts_with ~prefix:"//" rest then
      match String.index_from_opt rest 2 '/' with
      | Some at -> (String.sub rest 2 (at - 2), String.sub rest at (String.length rest - at))
      | None -> (String.sub rest 2 (String.length rest - 2), "/")
    else ("", rest)
  in
  if host <> "" && String.lowercase_ascii host <> "localhost" then
    Fault.other ({|File URL host must be "localhost" or empty on |} ^ Target.system);
  let hex at = int_of_string_opt ("0x" ^ String.sub path at 2) in
  let decoded = Buffer.create (String.length path) in
  let rec decode at =
    if at < String.length path then
      match if path.[at] = '%' && at + 2 < String.length path then hex (at + 1) else None with
      | Some 0x2f -> Fault.other "File URL path must not include encoded / characters"
      | Some code ->
          Buffer.add_char decoded (Char.chr code);
          decode (at + 3)
      | None ->
          Buffer.add_char decoded path.[at];
          decode (at + 1)
  in
  decode 0;
  normalize ("/" ^ Buffer.contents decoded)
