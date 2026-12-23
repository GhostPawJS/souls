(lang dune 3.20)
(using melange 1.0)
(name ghostpaw-souls)
(license MIT)
(generate_opam_files true)
(authors "Anonyfox <max@anonyfox.com>")
(maintainers "Anonyfox <max@anonyfox.com>")
(source (github GhostPawJS/souls))
(package
 (name ghostpaw-souls)
 (synopsis "Prompt evolution engine for agents")
 (description "Identities whose traits grow from evidence, with full history, on SQLite: a library, a command line and an MCP server.")
 (depends
  (ocaml (>= 5.4))
  conf-libcurl
  (melange :with-dev-setup)
  (hunt :with-test)))
