(* Text, numbers, JSON, dates, CSV and queues: what every other module takes for granted. *)

open Souls_engine
open Hunt.Prop

let valid = Gen.map Unicode.well_formed Gen.(oneof [ string; Sample.words 0 6 ])

let%prop "well formed text stays as it is" = fun (text : string) ->
  let text = Unicode.well_formed text in
  String.is_valid_utf_8 text && Unicode.well_formed text = text

let%prop "lowercase and collapsing are idempotent" = fun (text : string) ->
  let lower = Text.lowercase text and single = Text.collapse_spaces text in
  Text.lowercase lower = lower && Text.collapse_spaces single = single && Text.trim single = single

let small = Gen.(string_size ~gen:(oneof_list [ 'a'; 'b' ]) (int_range 0 8))

let%prop "replacing is splitting and joining" =
  forall ~count:1000 ~print:Print.(triple string string string)
    Gen.(triple small (string_size ~gen:(oneof_list [ 'a'; 'b' ]) (int_range 1 3)) small)
    (fun (text, pattern, by) ->
      let size = String.length pattern in
      let rec naive at =
        if at >= String.length text then ""
        else if at + size <= String.length text && String.sub text at size = pattern then by ^ naive (at + size)
        else String.make 1 text.[at] ^ naive (at + 1)
      in
      Text.replace_all text pattern by = naive 0)

let%prop "UTF-16 units are counted and cut" = fun (text : string) ->
  let text = Unicode.well_formed text in
  let units = Text.units text in
  Array.length units = Text.unit_count text && Text.first (Array.length units) text = text

(* {1 Numbers and JSON} *)

let%prop "a number reads back as itself" = fun (value : float) ->
  (not (Num.is_finite value)) || Num.of_text (Num.to_string value) = value

let json =
  Gen.(
    sized
    @@ fix (fun self size ->
           let scalar =
             oneof
               [
                 return Json.null;
                 map Json.boolean bool;
                 map (fun n -> Json.number (if Num.is_finite n then n +. 0. else 0.)) float;
                 map Json.text valid;
               ]
           in
           if size = 0 then scalar
           else
             let key = oneof_list [ "a"; "b"; "é"; "__proto__"; "10"; "2"; "" ] in
             let distinct fields = List.sort_uniq (fun (a, _) (b, _) -> compare a b) fields in
             (* Numbers come first in objects, as in JavaScript. *)
             let in_order fields =
               let numbers, words = List.partition (fun (key, _) -> Text.is_digits key) (distinct fields) in
               List.sort (fun (a, _) (b, _) -> compare (int_of_string a) (int_of_string b)) numbers @ words
             in
             oneof
               [
                 scalar;
                 map (Json.list Fun.id) (list_size (int_range 0 4) (self (size / 4)));
                 map (fun fields -> Json.record (in_order fields)) (list_size (int_range 0 4) (pair key (self (size / 4))));
               ]))

let%prop "JSON reads back as itself, printed either way" =
  forall ~count:500 ~print:Json.print json (fun value ->
      Json.parse (Json.print value) = value && Json.parse (Json.print_pretty value) = value)

let%prop "any text is JSON or refused [budget 1s: 5,000 texts]" =
  let part = Gen.oneof_list [ "{"; "}"; "["; "]"; ","; ":"; "\""; "\\u00"; "1"; "-"; "e"; "."; "true"; "null"; " "; "a" ] in
  forall ~count:5000 ~print:Print.string Gen.(map (String.concat "") (list_size (int_range 0 9) part)) (fun text ->
      match Json.parse text with
      | value -> Json.parse (Json.print value) = value
      | exception error -> Fault.message error <> "")

(* {1 Dates} *)

let%prop "days have the date that they are made of" =
  forall ~count:2000 ~print:Print.float
    Gen.(map (fun n -> float_of_int n *. 1000.) (int_range (-60_000_000_000) 250_000_000_000))
    (fun time ->
      let date = Calendar.of_time time in
      let midnight = Calendar.midnight date in
      Calendar.is_real date && midnight <= time && time < midnight +. Calendar.day_ms)

let%prop "a printed time reads back as itself" =
  forall ~count:2000 ~print:Print.float Gen.(map float_of_int (int_range 0 250_000_000_000_000)) (fun time ->
      Moment.resolve (Said (Calendar.to_iso time)) ~field:"at" { now = Some (At 0.); tz = None } = time)

(* {1 Small structures} *)

let%prop "a heap gives the least first" = fun (values : int list) ->
  let heap = Heap.create () in
  List.iter (Heap.add heap) values;
  let rec drain () = match Heap.pop heap with Some value -> value :: drain () | None -> [] in
  drain () = List.sort compare values

let%prop "the best few are those that sorting puts first" =
  forall ~print:Print.(pair int (list int)) Gen.(pair (int_range 0 8) (list (int_range 0 9))) (fun (limit, values) ->
      let tagged = List.mapi (fun index value -> (value, index)) values in
      let compare (a, _) (b, _) = Int.compare a b in
      Slice.best limit compare tagged = List.filteri (fun index _ -> index < limit) (List.stable_sort compare tagged))

(** The length of the shortest way from one text to the other, without any shortcut. *)
let rec distance a b =
  match (a, b) with
  | [], rest | rest, [] -> List.length rest
  | x :: a', y :: b' -> if x = y then distance a' b' else 1 + min (distance a' b) (distance a b')

let%prop "edits lead from one text to the other, and none is wasted [budget 1s: every way is tried]" =
  let lines = Gen.(list_size (int_range 0 7) (oneof_list [ "a"; "b"; "c" ])) in
  forall ~count:1000 ~print:Print.(pair (list string) (list string)) Gen.(pair lines lines) (fun (old, current) ->
      let edits = Difference.edits (Array.of_list old) (Array.of_list current) in
      let added = List.filter_map (function Difference.Added line -> Some line | Removed _ -> None) edits
      and removed = List.filter_map (function Difference.Removed line -> Some line | Added _ -> None) edits in
      let sum a b = List.sort compare (a @ b) in
      sum old added = sum current removed && List.length edits = distance old current)

(* {1 The formats of the catalogue} *)

let quoted cell = "\"" ^ Text.replace_all cell "\"" "\"\"" ^ "\""

let%prop "quoted CSV reads back as itself" =
  let cell = Gen.(map (String.concat "") (list_size (int_range 1 5) (oneof_list [ "a"; "\""; ","; "\n"; " "; "é"; "\r\n" ]))) in
  forall ~count:1000 ~print:Print.(list (list string))
    Gen.(list_size (int_range 1 4) (list_size (int_range 2 3) cell))
    (fun rows ->
      let text = String.concat "\n" (List.map (fun row -> String.concat "," (List.map quoted row)) rows) in
      Ether_format.csv_rows text = rows)

let%prop "whatever a catalogue sends is read or refused [budget 1s: 4,000 texts]" =
  let part =
    Gen.oneof_list [ "act"; "prompt"; ","; "\n"; "\""; "{"; "}"; "["; "]"; ":"; "\"prompts\""; "\"name\""; "\"x\""; "null"; "1"; "\000"; "\xff" ]
  in
  forall ~count:4000 ~print:Print.(pair string string)
    Gen.(pair (oneof_list [ "github-csv"; "github-json"; "other" ]) (map (String.concat "") (list_size (int_range 0 12) part)))
    (fun (kind, text) ->
      match Ether_format.parse ~kind text with
      | _ -> true
      | exception Fault.Souls ((Ether_parse | Ether_not_found), _) -> true)
