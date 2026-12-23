# @ghostpaw/souls — Architecture

Souls stores cognitive identity in SQLite through the structural `SoulsDb`
interface (`exec`, `prepare`, and `close`). Call `initSoulsTables` on the
consumer's database before using the `read` and `write` facades. The package
has no runtime dependencies.

## Model and lifecycle

A soul contains narrative essence and a generation counter. Traits attach
principles and provenance to that identity. Shards record observations and
associate them with souls; evidence reports analyze their relevance, source
diversity, age, and similarity. Crystallization checks gate refinement on
converging evidence.

Level-up plans consolidate, promote, carry, or merge traits. Validation checks
the plan before mutations are applied. Level history records snapshots for
rollback. Rendering combines the essence and active traits into an identity
block; reads do not evolve the stored identity.

## Boundaries

- The engine is written once in OCaml, in `core/`, and built twice: natively for
  the binary and the OCaml library, with Melange for the npm package. `native/`
  and `js/` hold the few modules that differ between the two platforms.
- `core/soul.ml`, `trait.ml`, `shard.ml`, `trace.ml`, `level.ml` and the modules
  next to them implement queries and mutations; `core/nesting.ml` coordinates
  transactions, including nested operations on a connection.
- `core/tool.ml`, `tools.ml` and the `*_tools.ml` modules wrap domain operations
  with JSON Schema definitions and structured success, no-op, clarification, and
  error results.
- `core/guides.ml` contains named Markdown procedures.
- `core/ether*.ml` maintains a separate template catalog. Sources are registered,
  fetched with ETag support, parsed, and refreshed transactionally. Search
  results can be manifested into souls in the identity database. Only catalog
  fetching uses the network; HTTP transports load when fetching starts.
- `src/demo/` implements the browser demonstration and its catalog snapshot;
  the snapshot is not embedded in the library entry point.

See [HUMAN.md](HUMAN.md) for direct library usage, [LLM.md](LLM.md) for the
structured tool facade, and [entities/](entities/) for domain details.
