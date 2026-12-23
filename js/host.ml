(** The process environment, on Node.js. The library also runs in browsers, where there is none: so
    nothing here may ask for [process] while loading, nor [env] at all. *)

type build = { variant : string; target : string }

let build () : build =
  let binary : bool =
    [%mel.raw
      {|(() => { try { return process.getBuiltinModule('node:sea').isSea(); } catch { return false; } })()|}]
  in
  let target : string =
    [%mel.raw {|`${process.platform === 'win32' ? 'windows' : process.platform}-${process.arch}`|}]
  in
  { variant = (if binary then "binary" else "npm"); target }

let env : string -> string option = [%mel.raw "name => globalThis.process?.env[name]"]
let arguments : unit -> string array = [%mel.raw "() => process.argv.slice(2)"]
let argv () = Array.to_list (arguments ())

(* {1 Streams} *)

let out : string -> unit = [%mel.raw "text => { process.stdout.write(text); }"]
let err : string -> unit = [%mel.raw "text => { process.stderr.write(text); }"]
let stdin_is_tty : unit -> bool = [%mel.raw "() => process.stdin.isTTY === true"]
let stdout_is_tty : unit -> bool = [%mel.raw "() => process.stdout.isTTY === true"]

let read_stdin : unit -> string =
  [%mel.raw
    {|() => {
	const { readSync } = process.getBuiltinModule('node:fs');
	const chunks = [];
	const chunk = Buffer.allocUnsafe(65536);
	for (;;) {
		let size;
		try {
			size = readSync(0, chunk);
		} catch (error) {
			if (error.code === 'EOF') break;
			if (error.code !== 'EAGAIN') throw error;
			Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 5);
			continue;
		}
		if (size === 0) break;
		chunks.push(Buffer.from(chunk.subarray(0, size)));
	}
	return Buffer.concat(chunks).toString('utf8');
}|}]

(* {1 Files} *)

type content = Content of string | Missing | Unreadable

(** Reads a file, or standard input for [-]. *)
let read_file path =
  let read : string -> (string -> content) -> content -> content -> content =
    [%mel.raw
      {|(path, content, missing, unreadable) => {
	try {
		return content(process.getBuiltinModule('node:fs').readFileSync(path === '-' ? 0 : path, 'utf8'));
	} catch (error) {
		return error?.code === 'ENOENT' ? missing : unreadable;
	}
}|}]
  in
  read path (fun text -> Content text) Missing Unreadable

(** The permissions of a file, or -1 if there is none. *)
let mode : string -> int =
  [%mel.raw
    {|path => {
	try {
		return process.getBuiltinModule('node:fs').statSync(path).mode & 0o7777;
	} catch {
		return -1;
	}
}|}]

(** Writes a file that must not exist yet. *)
let create_file : string -> string -> int -> unit =
  [%mel.raw
    "(path, text, mode) => { process.getBuiltinModule('node:fs').writeFileSync(path, text, { flag: 'wx', mode }); }"]

let rename : string -> string -> unit =
  [%mel.raw "(from, to) => { process.getBuiltinModule('node:fs').renameSync(from, to); }"]

let remove : string -> unit =
  [%mel.raw "path => { process.getBuiltinModule('node:fs').rmSync(path, { force: true }); }"]

let uuid : unit -> string = [%mel.raw "() => process.getBuiltinModule('node:crypto').randomUUID()"]

let exists : string -> bool = [%mel.raw "path => process.getBuiltinModule('node:fs').existsSync(path)"]

let is_directory : string -> bool =
  [%mel.raw
    {|path => process.getBuiltinModule('node:fs').statSync(path, { throwIfNoEntry: false })?.isDirectory() === true|}]

(** Creates missing directories; returns the system's error code on failure. *)
let make_directory : string -> string option =
  [%mel.raw
    {|path => {
	try {
		process.getBuiltinModule('node:fs').mkdirSync(path, { recursive: true });
	} catch (error) {
		return error.code;
	}
}|}]

let home : unit -> string = [%mel.raw "() => process.getBuiltinModule('node:os').homedir()"]
let join : string -> string -> string = [%mel.raw "(base, path) => process.getBuiltinModule('node:path').join(base, path)"]
let absolute : string -> string = [%mel.raw "path => process.getBuiltinModule('node:path').resolve(path)"]
let dirname : string -> string = [%mel.raw "path => process.getBuiltinModule('node:path').dirname(path)"]

(** The path that a [file:] URL names. *)
let path_of_url : string -> string =
  [%mel.raw "url => process.getBuiltinModule('node:url').fileURLToPath(new URL(url))"]
