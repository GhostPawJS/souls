# Changelog

All notable changes to this project are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- An OCaml library, `ghostpaw-souls`, with the module `Souls`.

### Changed

- The engine is written in OCaml. The npm package is transpiled from it and keeps its API, types, `node:sqlite` storage and zero runtime dependencies. Commands, output, MCP replies, the schema and stored data are unchanged.
- The Linux and macOS binaries are native executables of about 5 MB with SQLite built in. Linux binaries are static and also run on Alpine and other musl systems without `tzdata`, as all time zones are built in. The Windows binary still embeds Node.js.
- Dropping shards, readiness checks, soul profiles and trace statistics no longer slow down with the square of the number of pending shards.
- The cost of a drop, a readiness check, a rendered prompt and the shard counts of a soul depends on the shards of that soul, no longer on those of all souls.
- A `null` input, or `null` where text or a list is required, raises `SoulsValidationError` instead of a `TypeError`. Text in place of a list is refused as well; before, each of its letters counted. So is a `Set` or another iterable, which some filters took although the types ask for an array.
- Bundle sizes grow by a third to a half.
- Building from source needs opam with OCaml 5.4, dune and Melange.
- A `now` beyond 2^53, such as a time in nanoseconds, is refused before anything is written. 0.6.3 often stored it and could not read that table afterwards.

### Fixed

- Pages of traces with an offset no longer repeat rows for traces with several matching links.
- A blank trace search always reports the mode `substring`.
- A catalog source that is JSON `null`, or has prompts of the wrong types, raises `EtherParseError` instead of a `TypeError`. As before, the entries that are there stay.
- The command line survives a closed stderr.
- The MCP server opens the database again after a failed attempt.
- Restored the browser demo build by excluding Node.js crypto and filesystem imports.

## [0.6.3] - 2026-11-13

### Fixed

- Reject empty, whitespace-only, and literal `null` or `undefined` essence values before any write (library, tools and CLI; CLI exits 2). Read-modify-write callers can read the current essence from `soul show --json` at `data.profile.soul.essence`.
- Reject conflicting positional and flag trait IDs; clarify revise targets and that revert deactivates traits without restoring wording.
- Report successful operator essence updates without `--shard-ids` as a `note:` that the essence was written and no shards were linked, keeping the bypass details.
- Add a regression test that the CLI exits 0 without a stack trace when stdout closes after a committed write (for example piping into a failing `jq`).

### Changed

- Reduce bundle sizes (CLI 207 KB to 183 KB, MCP server 140 KB to 117 KB minified) by sharing schema setup, shard and trace queries, row projection and tool helpers, and by removing local dynamic imports in the executables. Results, guides and tool descriptions are unchanged.

## [0.6.2] - 2026-11-11

### Added

- `soul list` as an alias for `review list`.
- ISO datetimes without `Z` or an offset (for example `2026-11-11T02:02:00`) resolve in the `--tz`, `TZ` or host zone.
- Bare UUID soul references fall back to external IDs; failed lookups of a UUID suggest `ext:<uuid>`.
- `--busy-timeout <ms>` and `GHOSTPAW_SOULS_BUSY_TIMEOUT` set the SQLite lock wait (default 5000 ms); a lock wait prints one notice on stderr. `--timings` and `GHOSTPAW_SOULS_TIMINGS=1` print open, init and total timings to stderr. Both environment settings also apply to MCP connections.
- `--db` accepts `file:` URIs such as `file:///absolute/path/souls.db`.
- `shard retract <id> --reason <text>` and `shard supersede <id> --by <id>` withdraw evidence from readiness and citation scoring while keeping it; `shard show` and `shard history` return the withdrawal metadata. Tool callers use the `observe_soul` actions `retract`, `supersede`, `show` and `history`. Searches with status `all` still return withdrawn shards.

### Fixed

- The consumer smoke test resolves `npx` through `PATH`, so it runs on symlinked Node installations.

## [0.6.1] - 2026-11-10

### Added

- `trace roll <id> --next-due <date> [--as done|dropped] [--reason]` (tool action `roll`): settles a trace and records the next open one in one transaction, carrying text, tags, soul links and weight, with `supersedes` set to the old id.
- `trace record --batch file.jsonl` and `--batch -` (tool action `record_batch` with `items`, library `write.recordTraceBatch`): all lines are written in one transaction or none are, and errors name the line.
- `trace search <query>` (view `search`, `read.searchTraces`): FTS5 search over trace text and settle reasons ranked by bm25, with soul, role, state, tag, exclude-tag and tag-prefix filters. The index is created and backfilled by the first trace write and kept in sync by triggers; without it, search falls back to substring matching and reports `mode: 'substring'`.
- `--exclude-tag` (repeatable, `excludeTags`) and `--tag-prefix` (`tagPrefix`, or `--tag 'series:*'`) on `trace list`, `due`, `stats` and `search`, so `trace list --state open --exclude-tag belief` lists commitments only.
- `--limit`, `--offset` and `--all` on `trace list`, `due`, `changed` and `search`. JSON adds `total`, `truncated` and `next`; truncated results print a notice on stderr.
- `trace stats`: `chains` and `weights` default to 20 entries (`--limit`, `--all`) with `headsTotal`, `headsTruncated`, `weightsTotal` and `weightsTruncated`; `overdueBySoul` counts overdue traces for every linked soul with owner, counterpart and subject counts; `promiseSettleRateTagged` and its details count only traces tagged `promise`. Existing `overdue`, `promiseSettleRate` and `promiseSettleRateDetails` keep their 0.6.0 meaning.
- Multi-parent supersedes: `--supersedes` repeats (tool input accepts a number or an array). The first id stays in `supersedes`; the others are stored in `soul_trace_merges` and returned as `mergedFrom`.
- `--import` (tool input `import: true`) and `--updated-at` keep historical `updatedAt` values, so `trace changed` after a bulk import reports only later changes.
- Revision text of 256 characters or more is stored once per content hash in `soul_trace_texts`; `trace compact [--dry-run] [--vacuum]` (library `write.compactTraces`) rewrites older revisions the same way. History output is unchanged: on a copy of a 1,545-trace store, all 1,545 histories were byte-identical after compaction, snapshot bytes fell from 2,214,369 to 1,283,380 and the file from 4,968,448 to 4,235,264 bytes. 365 daily rolls of a 2 KB text store 287,873 instead of 1,793,781 bytes.
- Trace write results also carry the trace under `data`, next to the existing top-level fields.
- `souls call --help`, `call -h` and `call <tool> --help` print usage and exit 0.

### Fixed

- `trace record --at` no longer overwrites `--created-at`; the CLI now matches the `trace_soul` tool.
- Bare dates (`YYYY-MM-DD`, `DD.MM.YYYY`, `today`, `+Nd`) resolve in the `--tz`, `TZ` or host zone instead of UTC. A bare due date means 23:59:59.999 of that local day, as in 0.6.0 for UTC.

## [0.6.0] - 2026-11-10

### Added

- Traces: persistent, dated facts and commitments linked to souls with numeric roles (owner, counterpart, subject), category tags, a weight, an optional due date and a supersedes chain. See `docs/TRACES.md`.
- One closing verb: `trace settle <id> --as done|dropped --reason text`. `trace record --settled done --reason text` records something that already happened. Settled traces are final; corrections supersede them.
- Append-only trace revisions with a JSON snapshot per change; database triggers reject edits and deletes of revisions and deletes of traces.
- Read-only trace queries: `trace list`, `due`, `show`, `history`, `chain`, `changed --since` (traces, shards, revisions, level-ups and attunements since a date, with a cursor) and `stats` (overdue per soul, promise settle rate between two souls, weighted chain certainty, recency-decayed weight).
- MCP tools `trace_soul` and `review_traces`, the `record-and-settle-traces` skill, and `--trace-ids` on shard drops so shards cite traces as evidence.
- Date inputs accept epoch milliseconds, ISO 8601, `YYYY-MM-DD`, `DD.MM.YYYY`, `today`, `tomorrow`, `yesterday`, `+Nd` and `+Nh`, with `--tz`; storage stays integer epoch milliseconds.
- Opt-in `render --traces open|due` appends open commitments after the identity block; default render output is unchanged.
- Trace text and reasons that look like credentials are rejected; shard drops with such content succeed with a warning.
- `scripts/trace-migration-smoke.mjs <db copy>` checks an existing database copy for read-only opens and an additive first trace write.

### Changed

- Readiness requires at least one converged cluster: `minClusterSize` shards (default 3) from at least two sources. Shards citing the same live trace join one cluster, and trace weight raises priority. `--readiness legacy`, `GHOSTPAW_SOULS_READINESS=legacy` or `config set readiness legacy` restores the 0.5.1 gate.
- Trace tables are created by the first trace write. Opening, rendering and reviewing a 0.5.x database leave the file unchanged.
- Document writable database roots for sandboxed agent harnesses in the README and generated agent skill. Clarify which GhostPaw store owns identity, beliefs, relationships, work, procedures, and stable operational facts.

### Fixed

- CLI output to a closed pipe exits quietly instead of raising an unhandled EPIPE.
- The README names `~/.codex/config.toml` for Codex CLI MCP setup.

## [0.5.1] - 2026-11-09

### Added

- `-q` aliases `--quiet`; soul references accept slugs between external references and names in CLI and tool inputs. Array flags accept JSON arrays as well as repetition; shard-add help points to batch import.
- Optional `order: 'citations' | 'density'` for rendering and publication (`--order`), preserving citation-count order by default. The built-in foundation can omit provenance with `includeProvenance: false`.
- Configurable `minSourceDiversity` and `minSpreadDays` for crystallization checks, profiles, maintenance, observations, and evidence gates, with optional tool fields and CLI flags. Defaults remain two sources and one day.
- Profile payloads expose `freshness`, `headroom`, and `evidenceRatio` alongside the unchanged health formula.

### Changed

- Document citation-count rendering defaults, health factors, reference precedence, repeated array flags, and essence evidence through `soul update --shard-ids`.

### Fixed

- Crystallization priority uses creation time for souls that have never been attuned.
- Non-strict essence updates with an operator and reason no longer emit evidence-gate warnings; strict behavior is unchanged.
- `level validate` without a plan returns readiness and blockers successfully; validation with a plan is unchanged.
- Evidence alignment respects citations onto active traits. Suggestions distinguish uncited from semantically novel clusters and only suggest new traits for repeated evidence across sources.

## [0.5.0] - 2026-11-05

All new checks are opt-in. Without strict mode, existing calls behave as in 0.4.5 and only add warnings.

### Added

- Strict mode. It is on with `--strict`, `GHOSTPAW_SOULS_STRICT=1`, or `souls config set strict true` (stored per database; `--no-strict` or `strict: false` overrides). In strict mode `add_trait` and essence changes in `update_soul` need a crystallization-ready soul and at least one cited shard (`--shard-ids`). Without it the same checks print `warning: ...` and return `warnings`.
- `--operator <name>` records an operator correction that bypasses the strict evidence gate and the one-day observation gate; the bypass is logged in the revision history.
- Wording history: `revise_trait`, `update_soul`, `add_trait`, level-ups and reverts write `soul_revisions` rows (old text, new text, `--reason`, operator). `getRevisionHistory(db, { soulId, traitId, limit })`, `inspect_souls_item` with `history: true`, and `souls review <soul>`.
- `souls review <soul> --no-change [--reason text]` records a review without an identity change and stamps the soul as attuned.
- `refineWithEvidence` (tool action `refine_with_evidence`, CLI `refinement apply`) adds or revises a trait, cites shards and stamps attunement in one transaction; `expectedRevision` rejects a stale write with a conflict (exit 4).
- Dated shard import: `shard drop|add --occurred-at <iso> --idempotency-key <k> --ref <ref>`; a repeated key returns the existing shard with `duplicate: true`. `shard drop-batch --shards @file` and `shard add --batch @file` read a JSON array or JSON Lines (`@-` for stdin), with the same fields per item.
- External ids: `soul create|update --external-id <id>` (unique), `ext:<id>` wherever a soul reference is accepted, and `souls report --expect-ids @file` listing `missing:` and `extra:` ids (exit 1 when either is non-empty).
- `souls render <soul> [--budget chars] [--into file --marker souls] [--expect-hash sha256|none]`. With `--into`, only the block between `<!-- souls:begin -->` and `<!-- souls:end -->` is replaced (appended when absent), written atomically, and recorded in `soul_publications` with the file and block sha256. `--budget` covers the whole file: lowest-ranked traits are dropped first, then the essence is shortened, text outside the markers is never trimmed, and cuts are reported (`trimmed: ...`). A budget that cannot be met writes nothing. A file hash that differs from `--expect-hash` exits 4 without writing.
- `souls diff <soul> --against <file|->` compares the rendered block with the published one; exit 0 when identical, 1 on drift.
- `souls config get|set|list`, `--trait-limit <n>` on commands that check capacity, shard `status` filters, and paged results with `total` and `hasMore`.
- `GHOSTPAW_OUTPUT=json` selects JSON output; without `--db` or `GHOSTPAW_SOULS_DB` the CLI prints `using default db <path>` on stderr (`--quiet` or `GHOSTPAW_QUIET=1` hides it).

### Fixed

- `revert_level_up` keeps merged traits (marked `reverted`) and their citations, restores the recorded trait states and essence, and only restores shards faded by that level-up.
- `reactivate_trait` and level-up plans check the trait limit: a plan must reduce the active count or end within the limit. This warns by default and fails in strict mode.
- Readiness uses each shard's occurrence time; a one-day spread made only of backfilled shards from a single source no longer counts.
- Shard lists and searches default to 100 results (max 1000); evidence reports render at most 5 members per cluster (`+N more`). Query and tag filters now apply together.
- Staleness is measured from a trait's latest citation, alignment compares all cluster members, and the English-only negation cues of tension detection are documented and extendable with `negationWords`.
- Maintenance fades shards and checks readiness in one transaction. The single-drop facade accepts `occurredAt`, `manage_soul` exposes `slug`, and `refine_soul` accepts `traitLimit`.
- Database directory creation failures exit 2 with a clear message.

### Changed

- Remove landing page sources and the automated site deployment workflow; retain the demo build tooling. Demo fonts can be supplied through `DOCS_FONT_DIR`.

## [0.4.5] - 2026-10-28

### Security

- CLI values are literal by default, including a leading `@`. Before this release any CLI flag value starting with `@` was read from a file. Only `soul create|update --essence` is file-capable now: `@path` reads the file as UTF-8, `@-` reads stdin and `@@text` passes a literal `@text`. An empty path or an unreadable file exits 2 and names the path, without file contents or the OS error text. Help marks it `(@file, @- stdin, @@ literal @)`.

## [0.4.4] - 2026-10-28

### Added

- `skill --short` prints a compact command cheat sheet.

### Fixed

- Skill guide listings use runnable commands instead of reference file links.
- Skill and describe parameter tables include nested object and array fields with nonempty descriptions.

### Changed

- README and site add a labelled install line that also adds ~/.local/bin to ~/.profile, and a pinned line on the site.

## [0.4.3] - 2026-10-28

### Added

- Machine-friendly `--version --short` and `--version --json` CLI output.
- `GHOSTPAW_NO_MODIFY_PATH=1` skips the Windows installer’s persistent user PATH edit.

## [0.4.2] - 2026-10-27

### Changed

- Embed workflow guides in the CLI with listing and help, and include nested parameter rows and schema-checked call examples in generated skills.
- Validate facade inputs before invoking tool handlers and include recovery shapes for invalid input.
- Release binaries are the default installation path in the README and generated skill, with explicit installer targets and variant labels in human version output.

## [0.4.1] - 2026-10-27

### Fixed

- Creating, renaming or awakening a soul with a name or slug that is already taken fails with a clear message (`A soul with name "Reviewer" already exists (ID 1); choose a different name.`) instead of SQLite's raw `UNIQUE constraint failed: souls.name` system error.
- Flag values that start with dashes are accepted; only a following `--name` token counts as the next flag.

## [0.4.0] - 2026-10-27

### Added

- 19 schema-derived command paths: `search`, `review`, `soul create|show|update|retire|awaken`, `shard drop|drop-batch|reveal`, `refinement add|revise|revert|reactivate|cite|attune`, and `level validate|up|revert`. Per-command help and bash, zsh and fish completions are included. Core commands work offline; search reads behavioral shards.
- Standalone binaries for linux-x64, linux-arm64, darwin-arm64, darwin-x64 and windows-x64, with SHA256SUMS and build attestations. Binaries are unsigned; macOS builds use ad-hoc signing.
- `install.sh` and `install.ps1` refuse checksum mismatches. Release install checks cover ubuntu-24.04, macos-15 and windows-2025.

### Changed

- Noun-verb commands support global output flags and exit codes 0 (success), 1 (tool error), 2 (usage), 3 (not found or clarification), 4 (conflict), and 70 (internal error). Existing CLI forms retain their output and exit codes.
- `SurfaceTool` accepts an optional `cli` mapping. MCP metadata remains unchanged.


## [0.3.0] - 2026-10-24

### Added

- MCP stdio server and public MCP subpath, with protocol negotiation and tool annotations.
- CLI for tool discovery, calls, and skill output.
- Generated Agent Skills, client and directory manifests, and MCP Bundle metadata.
- Dockerfile for persistent container hosting.
- Package, size, API, startup, and guardrail checks, plus offline benchmarks.


## [0.2.3] - 2026-10-24

### Added

- Document architecture, package usage, and contribution and release conventions.
- Verify that the package has no runtime dependencies in CI and releases.

### Changed

- Load HTTP transports on the first ether fetch instead of at package import.
- Enable WAL for file-backed ether databases and a five-second busy timeout for all ether connections.

### Fixed

- Correct README ether and tool examples to match the public API.

## [0.2.2] - 2026-04-06

### Added

- Add Playwright coverage for the demo, including ether search.

### Changed

- Publish releases through GitHub OIDC trusted publishing.

### Fixed

- Correct workflow configuration and format browser test calls.

## [0.2.1] - 2026-03-29

### Changed

- Remove the internal ether database opener from the public barrel to avoid loading SQLite in the package bundle.

## [0.2.0] - 2026-03-27

### Added

- Add ether catalog discovery and the browser demo.
- Document the domain model, usage, and entity mechanics.

## 0.1.0 - 2026-03-26

### Added

- Introduce SQLite-backed souls, traits, shards, and level-up operations with tests.
- Provide tool definitions, skills, and the built-in Mentor identity.
- Establish package configuration and CI and release workflows.

[Unreleased]: https://github.com/GhostPawJS/souls/compare/v0.6.3...HEAD
[0.6.3]: https://github.com/GhostPawJS/souls/compare/v0.6.2...v0.6.3
[0.6.2]: https://github.com/GhostPawJS/souls/compare/v0.6.1...v0.6.2
[0.6.1]: https://github.com/GhostPawJS/souls/compare/v0.6.0...v0.6.1
[0.6.0]: https://github.com/GhostPawJS/souls/compare/v0.5.1...v0.6.0
[0.5.1]: https://github.com/GhostPawJS/souls/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/GhostPawJS/souls/compare/v0.4.5...v0.5.0
[0.4.5]: https://github.com/GhostPawJS/souls/compare/v0.4.4...v0.4.5
[0.4.4]: https://github.com/GhostPawJS/souls/compare/v0.4.3...v0.4.4
[0.4.3]: https://github.com/GhostPawJS/souls/compare/v0.4.2...v0.4.3
[0.4.2]: https://github.com/GhostPawJS/souls/compare/v0.4.1...v0.4.2
[0.4.1]: https://github.com/GhostPawJS/souls/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/GhostPawJS/souls/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/GhostPawJS/souls/compare/v0.2.3...v0.3.0
[0.2.3]: https://github.com/GhostPawJS/souls/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/GhostPawJS/souls/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/GhostPawJS/souls/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/GhostPawJS/souls/releases/tag/v0.2.0
