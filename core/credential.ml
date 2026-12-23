(** Recognizes texts that contain a password, a key or a token. *)

let is_lower code = code >= 97 && code <= 122
let is_digit code = code >= 48 && code <= 57
let is_alphanumeric code = is_lower code || is_digit code || (code >= 65 && code <= 90)
let is_word code = is_alphanumeric code || code = 95

(** Where the run of matching codes that starts at [from] ends. *)
let rec run text test from =
  if from < Text.length text && test (Text.code text from) then run text test (from + 1) else from

(** Whether [test] holds for the offset behind some occurrence of [opening]. *)
let after text opening test =
  let rec search from =
    match Text.find_from text from opening with
    | -1 -> false
    | at -> test at (at + Text.length opening) || search (at + 1)
  in
  search 0

let is_private_key text =
  after text "-----begin " (fun _ from ->
      let closes at = Text.find_from text at "private key-----" = at in
      closes from
      ||
      let word = run text is_lower from in
      word > from && word < Text.length text && Text.code text word = 32 && closes (word + 1))

let has_prefixed text opening test ~least =
  after text opening (fun _ from -> run text test from - from >= least)

(* The names are followed by = or : and by something. *)
let names =
  [ "password"; "passwd"; "secret"; "token"; "apikey"; "api_key"; "api-key" ]

let is_assigned text name =
  after text name (fun at from ->
      (at = 0 || not (is_word (Text.code text (at - 1))))
      &&
      let sign = Text.skip_spaces text from in
      sign < Text.length text
      && (Text.code text sign = 61 || Text.code text sign = 58)
      && Text.skip_spaces text (sign + 1) < Text.length text)

let is_in text =
  let text = Text.lowercase_ascii text in
  is_private_key text
  || List.exists
       (fun opening -> has_prefixed text opening is_word ~least:1)
       [ "ghp_"; "gho_"; "github_pat_" ]
  || has_prefixed text "sk-" is_alphanumeric ~least:20
  || has_prefixed text "akia" is_alphanumeric ~least:16
  || List.exists
       (fun kind -> has_prefixed text ("xox" ^ kind ^ "-") (fun code -> is_alphanumeric code || code = 45) ~least:1)
       [ "a"; "b"; "p"; "r"; "s" ]
  || has_prefixed text "npm_" is_alphanumeric ~least:36
  || List.exists (is_assigned text) names
