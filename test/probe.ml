(* Evaluates platform primitives for the comparison with Node.js: one request per line, [op hex...],
   one hex answer per line. *)
open Souls_engine

let of_hex hex =
  String.init (String.length hex / 2) (fun i -> Char.chr (int_of_string ("0x" ^ String.sub hex (2 * i) 2)))

let to_hex text = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq text)))
let bits hex = Int64.float_of_bits (Int64.of_string ("0x" ^ hex))
let of_bits value = Printf.sprintf "%Lx" (Int64.bits_of_float value)

let answer = function
  | [ "parse"; text ] -> (
      match Json.parse (of_hex text) with
      | json -> Json.print json ^ Json.print_pretty json
      | exception error -> Fault.message error)
      |> Unicode.well_formed
  | [ "text"; text ] ->
      let text = of_hex text in
      Json.print
        (Json.list Json.text
           [
             Text.lowercase text; Text.trim text; Text.collapse_spaces text; Text.replace_spaces text;
             Text.first 5 text; string_of_bool (Text.is_blank text); Num.to_string (Num.of_text text);
             string_of_int (Text.unit_count text); String.concat "|" (Text.letter_runs text);
             Sha256.hex text;
           ])
  | [ "number"; value ] ->
      let value = bits value in
      String.concat " "
        [ Num.to_string value; (if Float.abs value < 1e15 then Num.fixed value 2 else "-"); Num.to_string (Num.round value) ]
  | [ "math"; a; b ] -> of_bits (Num.exp (bits a)) ^ " " ^ of_bits (Num.log (bits b)) ^ " " ^ of_bits (Num.pow 0.5 (bits a))
  | [ "zone"; name; time ] ->
      let zone = match of_hex name with "" -> Zone.host () | name -> Option.get (Zone.named name) in
      Num.to_string (Zone.offset zone (bits time))
  | _ -> "?"

let () =
  try
    while true do
      print_endline (to_hex (answer (String.split_on_char ' ' (input_line stdin))))
    done
  with End_of_file -> ()
