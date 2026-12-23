(* What the C part links with. A static release also needs what libcurl was built with, which only
   pkg-config knows. *)
let () =
  if Sys.file_exists "/etc/alpine-release" then (
    print_string "(";
    flush stdout;
    if Sys.command "pkg-config --static --libs libcurl" <> 0 then exit 1;
    print_string ")")
  else print_string "(-lcurl)"
