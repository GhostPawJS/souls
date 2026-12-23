(** Bringing the catalogue up to date, the only work here that needs the network. *)

let ( let* ) = Task.bind
let most_redirects = 5

(** Fetches a text; with an [etag], the status is 304 and the text empty if nothing has changed. *)
let fetch ?etag ?(timeout = 30_000.) url =
  let failed message = Fault.raise_ Ether_fetch message in
  let etag = if etag = Some "" then None else etag in
  let headers =
    ("User-Agent", "ghostpaw-souls-ether/0.1") :: Codec.optional "If-None-Match" Fun.id etag
  in
  let rec request url redirects =
    if redirects > most_redirects then
      failed ("Too many redirects (>" ^ Num.show most_redirects ^ ").");
    Task.Fetch
      ( { url; headers; timeout },
        function
        | Timed_out -> failed ("Request timed out after " ^ Num.to_string timeout ^ "ms.")
        | Failed message -> failed message
        | Answer response -> (
            match (response.status, response.location) with
            | 304, _ ->
                let etag = if response.etag = None then etag else response.etag in
                Task.Done { response with etag; body = "" }
            | (301 | 302 | 307 | 308), Some next -> request next (redirects + 1)
            | ((301 | 302 | 307 | 308) as status), None ->
                failed ("Redirect " ^ Num.show status ^ " without Location header.")
            | status, _ when status < 200 || status > 299 ->
                failed ("HTTP " ^ Num.show status ^ " for " ^ url)
            | _ -> Done response) )
  in
  request url 0

type result = {
  source_id : string;
  entries_written : int;
  is_skipped : bool;  (** nothing had changed *)
  duration : float;  (** milliseconds *)
}

let replace db (source : Ether.source) (response : Task.response) =
  let entries = Ether_format.parse ~kind:source.kind response.body in
  let now = Clock.now () and count = List.length entries in
  Db.transaction db (fun () ->
      Db.run db "DELETE FROM ether_entries WHERE source_id = ?" [ Db.of_text source.id ];
      List.iter
        (fun (entry : Ether_format.entry) ->
          Db.run db
            "INSERT INTO ether_entries (source_id, external_id, name, description, content, category, tags, metadata, fetched_at) VALUES (?, ?, ?, ?, ?, ?, NULL, ?, ?)"
            [
              Db.of_text source.id;
              Db.of_text entry.external_id;
              Db.of_text entry.name;
              Db.of_text entry.description;
              Db.of_text entry.content;
              Db.of_text_opt entry.category;
              Db.of_text_opt entry.metadata;
              Db.of_real now;
            ])
        entries;
      Ether.rebuild_search db;
      Db.run db
        "UPDATE ether_sources SET etag = ?, last_fetched_at = ?, entry_count = ? WHERE id = ?"
        [ Db.of_text_opt response.etag; Db.of_real now; Db.of_int count; Db.of_text source.id ]);
  count

(** Fetches a source again, and replaces its entries if it has changed. *)
let source ?timeout db id =
  let start = Clock.now () in
  let source = Ether.demand_source db id in
  let* response = fetch source.url ?etag:source.etag ?timeout in
  let is_skipped = response.status = 304 in
  let entries_written =
    if not is_skipped then replace db source response
    else (
      Db.run db "UPDATE ether_sources SET last_fetched_at = ? WHERE id = ?"
        [ Db.of_real (Clock.now ()); Db.of_text id ];
      source.entry_count)
  in
  Task.Done { source_id = id; entries_written; is_skipped; duration = Clock.now () -. start }

(** All of them, one after the other; the first problem ends it. *)
let all ?timeout db =
  Task.each (Ether.sources db) (fun (known : Ether.source) -> source ?timeout db known.id)
