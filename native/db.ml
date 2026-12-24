(** SQLite access over the vendored engine. Statements are prepared once per connection. *)

type handle [@@immediate]
type statement [@@immediate]
type row = statement
type col = int
type param = Null | Integer of int | Real of float | Text of string

external sqlite_open : string -> handle = "souls_db_open"
external sqlite_close : handle -> unit = "souls_db_close"
external sqlite_exec : handle -> string -> unit = "souls_db_exec"
external number : int -> statement = "%identity"
external sqlite_prepare : handle -> string -> statement = "souls_db_prepare"
external finalize : statement -> unit = "souls_db_finalize" [@@noalloc]
external bind : statement -> param list -> unit = "souls_db_bind"
external step : statement -> bool = "souls_db_step"
external reset : statement -> unit = "souls_db_reset" [@@noalloc]
external last_rowid : handle -> int = "souls_db_rowid" [@@noalloc]
external changes : handle -> int = "souls_db_changes" [@@noalloc]
external sqlite_idle : handle -> bool = "souls_db_idle" [@@noalloc]
external int : row -> col -> int = "souls_col_int" [@@noalloc]
external real : row -> (col[@untagged]) -> (float[@unboxed]) = "souls_no_bytecode" "souls_col_real" [@@noalloc]
external text : row -> col -> string = "souls_col_text"
external is_null : row -> col -> bool = "souls_col_null" [@@noalloc]
external column_type : row -> col -> int = "souls_col_type" [@@noalloc]

type cached = { mutable statement : statement; mutable busy : bool }

type t = {
  handle : handle;
  statements : (string, cached) Hashtbl.t;
  mutable depth : int;
  mutable patience : Patience.t option;
  mutable is_open : bool;
}

(* {1 Connections} *)

(** Opens a file for writing, or for reading if that is all it allows, and creates it if need be. *)
let open_ path =
  (* SQLite would stop reading there and open another file. The words are those of Node. *)
  if String.contains path '\000' then
    Fault.other {|The "path" argument must be a string, Uint8Array, or URL without null bytes.|};
  { handle = sqlite_open path; statements = Hashtbl.create 32; depth = 0; patience = None; is_open = true }

let is_open db = db.is_open
let demand_open db = if not db.is_open then Fault.other "database is not open"

let close db =
  demand_open db;
  if Hashtbl.fold (fun _ cached busy -> busy || cached.busy) db.statements false then
    Fault.other "database is in use";
  db.is_open <- false;
  Hashtbl.iter (fun _ cached -> finalize cached.statement) db.statements;
  Hashtbl.reset db.statements;
  sqlite_close db.handle

let exec db sql =
  demand_open db;
  sqlite_exec db.handle sql

(** Whether no transaction is open, not even one that a caller began with {!exec}. *)
let is_idle db =
  demand_open db;
  sqlite_idle db.handle

let prepare db sql =
  demand_open db;
  sqlite_prepare db.handle sql

let check db sql = finalize (prepare db sql)

(* {1 Parameters and columns} *)

let of_int value = Integer value
let of_real value = Real value
let of_text value = Text value
let of_text_opt = function Some value -> Text value | None -> Null
let of_int_opt = function Some value -> Integer value | None -> Null
let of_real_opt = function Some value -> Real value | None -> Null
let col index _name : col = index

(** As in Node.js, an integer that a float does not hold exactly is an error. *)
let real row col =
  let number = real row col in
  if Float.abs number > 9007199254740991. && column_type row col = 1 then
    Fault.other ("Value is too large to be represented as a JavaScript number: " ^ text row col);
  number

let int_opt row col = if is_null row col then None else Some (int row col)
let real_opt row col = if is_null row col then None else Some (real row col)
let text_opt row col = if is_null row col then None else Some (text row col)

external column_count : row -> int = "souls_col_count" [@@noalloc]
external column_name : row -> int -> string = "souls_col_name"

(** Everything in a row by the names of its columns, for tables whose columns may come in any
    order. *)
let fields row =
  List.init (column_count row) (fun at ->
      ( column_name row at,
        match column_type row at with
        | 1 | 2 -> Json.number (real row at)
        | 3 -> Json.text (text row at)
        | _ -> Json.null ))

(* {1 Statements} *)

let not_yet = number 0

(** Runs [use] on the cached statement; a nested use of the same SQL gets its own.

    A signal handler may raise an exception wherever memory is allocated. Hence what must not be
    forgotten, a new statement or that one is in use, is noted without allocating in between. *)
let with_statement db sql params use =
  demand_open db;
  let cached =
    match Hashtbl.find_opt db.statements sql with
    | Some cached -> cached
    | None ->
        let cached = { statement = not_yet; busy = false } in
        Hashtbl.add db.statements sql cached;
        cached
  in
  if cached.busy then (
    let statement = prepare db sql in
    match
      bind statement params;
      use statement
    with
    | result ->
        finalize statement;
        result
    | exception error ->
        finalize statement;
        raise error)
  else (
    if cached.statement = not_yet then cached.statement <- prepare db sql;
    match
      cached.busy <- true;
      bind cached.statement params;
      use cached.statement
    with
    | result ->
        reset cached.statement;
        cached.busy <- false;
        result
    | exception error ->
        reset cached.statement;
        cached.busy <- false;
        raise error)

let one db sql params read =
  with_statement db sql params (fun row -> if step row then Some (read row) else None)

let all db sql params read =
  with_statement db sql params (fun row ->
      let[@tail_mod_cons] rec rows () =
        if step row then
          let value = read row in
          value :: rows ()
        else []
      in
      rows ())

let iter db sql params visit =
  with_statement db sql params (fun row ->
      while step row do
        visit row
      done)

(* {1 Patience} *)

(** Has writes wait for other processes; for connections that souls opened itself. *)
let be_patient db patience = db.patience <- Some patience

let patiently db act =
  match db.patience with
  | Some patience when sqlite_idle db.handle -> Patience.run (exec db) patience act
  | _ -> act ()

(* {1 Writing} *)

let run db sql params =
  List.iter (function Real value -> Exact.demand value | _ -> ()) params;
  if db.depth > 0 && sqlite_idle db.handle then Nesting.refuse_rest ();
  patiently db (fun () -> with_statement db sql params (fun row -> ignore (step row)))

let insert db sql params =
  run db sql params;
  last_rowid db.handle

let change db sql params =
  run db sql params;
  changes db.handle

(* {1 Transactions} *)

let transaction db body =
  Nesting.transaction ~exec:(exec db) ~is_idle:(fun () -> is_idle db) ~patiently:(patiently db) ~depth:db.depth
    ~set_depth:(fun depth -> db.depth <- depth)
    body
