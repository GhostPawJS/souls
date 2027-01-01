# @ghostpaw/souls — Human Developer Guide

> For human developers using the direct `read` / `write` / `ether` API.

If you are building an LLM harness with tools and skills, read
[`LLM.md`](LLM.md) instead. This document covers the direct package surface
for ordinary TypeScript code.

## Setup

```ts
import { DatabaseSync } from 'node:sqlite';
import { initSoulsTables, read, write } from '@ghostpaw/souls';

const db = new DatabaseSync('souls.db');
initSoulsTables(db);
```

Call `initSoulsTables` on writable connections to create or upgrade the schema.
For a current database, direct readers can open `new DatabaseSync('souls.db', { readOnly: true })`
and skip initialization. Direct callers manage their own schema compatibility.

## Read-only access and migration

The CLI and file-backed MCP server open `search_souls`, `inspect_souls_item` and
`review_traces` read-only. This includes `search`, `soul show` and `trace list`.
A missing database stays absent and the CLI exits 3. Reads leave older schemas
unchanged and treat missing fields and tables as empty.

Run `ghostpaw-souls migrate --db ./souls.db` to create or upgrade a database.
It is safe to repeat. Write tools also initialize the schema automatically.
`review_souls` opens writable for every view. `review <soul> --no-change`
records a review.

Use `ghostpaw-souls --read-only search evidence` or `ghostpaw-souls mcp --read-only`
to refuse writes, including migration and review recording.

Both `createSoulsMcpServer` and `serveSoulsMcp` accept `{ dbPath, readOnly: true }`.
When you supply `db`, the server leaves ownership and SQLite settings with you.
The flag still rejects write tools.

The `db` handle is a `DatabaseSync` from Node 24's built-in `node:sqlite`.
Every function in `read` and `write` takes it as the first argument.

## Souls

### Create

```ts
const soul = write.createSoul(db, {
  name: 'Reviewer',
  essence: 'I review code by reading for intent before scanning for bugs.',
  description: 'Code review specialist',
  slug: 'reviewer', // optional machine-friendly alias
});
// soul.id, soul.level (starts at 1), soul.createdAt
```

Name must be unique among active souls. Essence is narrative prose — research
shows narrative backstories improve behavioral consistency by 18–27% over trait
enumerations.

### Query

```ts
const soul = read.getSoul(db, soulId);
const soul = read.getSoulByName(db, 'Reviewer');
const all = read.listSouls(db);          // active souls
const dormant = read.listDormantSouls(db); // retired souls
```

### Update

```ts
write.updateSoul(db, soulId, {
  name: 'Senior Reviewer',
  description: 'Updated description',
});
```

This is an administrative escape hatch. Updating `essence` directly bypasses
the evolutionary lifecycle — use it for bootstrapping or correcting errors,
not for routine refinement.
Empty, whitespace-only and literal `'null'` or `'undefined'` essences throw
before any write, so a failed upstream read cannot wipe a soul.

### Render

```ts
const markdown = read.renderSoul(db, soulId);
const verbose = read.renderSoul(db, soulId, { includeProvenance: true });
```

Returns the identity block as markdown: name, description, essence, and active
traits ordered by citation density (most-evidenced first for primacy
compliance). This is what goes into a system prompt.

In lean mode (default), traits are rendered as principles only. With
`includeProvenance: true`, each trait includes its evidence chain.

### Profile

```ts
const profile = read.getSoulProfile(db, soulId);
// profile.soul           — the SoulRecord
// profile.activeTraits   — current active traits
// profile.activeTraitCount
// profile.traitLimit     — default 10
// profile.atCapacity     — true when trait count >= limit
// profile.pendingShardCount
// profile.crystallizationReady — true when refinement is eligible
// profile.health         — 0..1 composite score
```

The health score combines trait freshness, capacity headroom, and evidence
availability into a single number. Higher means the soul is in better shape
for continued growth.

### Lifecycle

```ts
write.retireSoul(db, soulId);              // enter dormancy
write.awakenSoul(db, soulId);              // restore from dormancy
write.awakenSoul(db, soulId, { name: 'Reviewer v2' }); // awaken with new name
```

Dormancy preserves full history. A retired soul can be awakened at any time.

## Traits

### Add

```ts
const trait = write.addTrait(db, soulId, {
  principle: 'Read the PR description before the diff.',
  provenance: 'Reviews that started with code missed architectural intent 3 of 4 times.',
});
// trait.id, trait.generation, trait.status ('active')
```

Both `principle` and `provenance` are required. No provenance, no trait.

### Query

```ts
const active = read.listTraits(db, soulId, { status: 'active' });
const all = read.listTraits(db, soulId); // all statuses
const gen2 = read.listTraits(db, soulId, { generation: 2 });
const trait = read.getTrait(db, traitId);
const count = read.countActiveTraits(db, soulId);
const limit = read.getTraitLimit(); // default 10
```

### Revise

```ts
write.reviseTrait(db, traitId, {
  principle: 'Updated principle text',
  provenance: 'Updated evidence chain',
});
```

Either field can be omitted to keep its current value.

### Revert and Reactivate

```ts
write.revertTrait(db, traitId);       // soft-remove from active set
write.reactivateTrait(db, traitId);   // restore to active
```

Reverted traits preserve their full record for audit. Consolidated and
promoted traits can also be reactivated if the judgment was wrong.

### Status Lifecycle

| Status | Meaning | Reaches via |
|--------|---------|-------------|
| `active` | Live, rendered every turn | addTrait, reactivateTrait |
| `consolidated` | Merged into a richer trait during level-up | levelUp |
| `promoted` | Absorbed into the essence during level-up | levelUp |
| `reverted` | Removed from active set, record preserved | revertTrait |

## Shards

### Drop

```ts
const result = write.dropShard(db, {
  content: 'Reviewer caught a naming inconsistency by reading the RFC first.',
  source: 'session',
  soulIds: [soulId],
  tags: ['code-review', 'architecture'],   // optional
  sealed: false,                            // optional, default false
});
// result.shard                    — the inserted ShardRecord
// result.crystallizationTriggers  — soul IDs that crossed the threshold
```

Content is auto-normalized: trimmed, whitespace collapsed, punctuation noise
stripped. Tags are lowercased, trimmed, and deduplicated.

### Batch Drop

```ts
const result = write.dropShards(db, [
  { content: 'Obs 1', source: 'session', soulIds: [soulId] },
  { content: 'Obs 2', source: 'delegation', soulIds: [soulId] },
]);
// result.shards                   — array of ShardRecords
// result.crystallizationTriggers  — deduplicated soul IDs
```

Batch writes run in a single transaction. Fail-fast: if any shard is invalid,
nothing is written.

### Sealed Shards

```ts
const result = write.dropShard(db, {
  content: 'Deferred observation from a quest.',
  source: 'quest_turnin',
  soulIds: [soulId],
  sealed: true,
});

// Later, reveal them:
write.revealShards(db, [result.shard.id]);
```

Sealed shards are hidden from evidence reports and crystallization checks
until explicitly revealed.

### Cite

```ts
write.citeShard(db, shardId, traitId);
```

Links a shard to the trait it informed. When a shard accumulates enough
citations (default 2), it fades automatically during maintenance.

### Query

```ts
const shards = read.listShards(db, { soulId, source: 'session', limit: 50 });
const results = read.searchShards(db, 'naming inconsistency', { soulId });
const pending = read.pendingShardCount(db, soulId);
const bySource = read.shardCountsBySource(db, soulId);
const byTag = read.shardCountsByTag(db, soulId);
const perSoul = read.shardCountsPerSoul(db);
```

`searchShards` uses FTS5 full-text search, ordered by recency. Both query
functions default to 100 results and cap explicit limits at 1000. Both accept
`status: 'pending' | 'sealed' | 'faded' | 'all'` and `offset`. Lists default to
pending unsealed shards; searches default to all statuses. Query and tags are
combined with AND. Use `listShardsPage` / `searchShardsPage` for
`{ items, total, hasMore }`; facade and CLI JSON retain `shards` and `count`
and add `total` and `hasMore`.

### Source Labels

The `source` field is an open string representing an independent evidence
channel. Examples:

| Label | Origin |
|-------|--------|
| `session` | direct observation during a work session |
| `delegation` | task outcome from a sub-agent |
| `user_feedback` | explicit human feedback |
| `retrospective` | post-session reflection |
| `codex` | belief revision from the codex faculty |
| `affinity` | relationship interaction from the affinity faculty |

The package never interprets source values. It only uses them for
source-diversity counting during crystallization — evidence from 2+
independent channels is required before refinement.

## Maintenance

```ts
const result = read.runMaintenance(db);
// result.fadedShardCount  — shards that just faded (cited by 2+ traits)
// result.readySouls       — souls eligible for refinement
```

Maintenance is deterministic, sub-millisecond, and costs no tokens. Run it
frequently — before each refinement check, on every session start, or on a
schedule. Fades exhausted shards and returns crystallization readiness for all
active souls.

### Crystallization Readiness

```ts
const ready = read.crystallizationReadiness(db);
// Array of { soulId, pendingCount, sourceDiversity, ageSpreadDays,
//            clusterCount, priorityScore }
```

A soul becomes crystallization-ready when it has enough pending shards from
2+ distinct sources spanning 1+ days, with sufficient cluster diversity. The
`priorityScore` ranks which soul would benefit most from refinement.

## Evidence Reports

```ts
const report = read.formatEvidence(db, soulId);
// report.pendingCount
// report.clusters            — shards grouped by theme
// report.traitSignals        — per-trait health: tenure, citations, staleness
// report.tensions            — detected contradictions between traits
// report.consolidationSuggestions — trait pairs similar enough to merge
// report.promotionCandidates — traits ready to absorb into essence
// report.suggestedActions    — ranked list of recommended mutations
// report.shardVelocity       — shards per day
// report.renderedMarkdown    — the full report as readable markdown
```

The evidence report pre-digests the raw shard pool into actionable
intelligence. Clusters are weighted by source diversity and freshness.
Trait signals detect staleness and redundancy with the essence. All
thresholds are deterministic — trigram Jaccard, FTS5 BM25, count-based.

## Level-Up

### Validate a Plan

```ts
const validation = read.validateLevelUpPlan(db, soulId, plan, { strict: true });
const { errors, warnings } = validation;
// validation.error?.missingTraitIds    — active traits not accounted for
// validation.error?.duplicateTraitIds  — traits appearing in multiple groups
// validation.error?.invalidTraitIds    — IDs that don't belong to this soul
// warnings                  — weak consolidation, premature promotion
```

A level-up plan must account for every active trait — consolidate, promote,
or carry. Validation catches missing or duplicated traits before execution.

### Execute

```ts
const plan = {
  newEssence: 'Rewritten essence with promoted knowledge woven in.',
  consolidations: [
    {
      sourceTraitIds: [traitA.id, traitB.id],
      mergedPrinciple: 'The deeper principle behind both.',
      mergedProvenance: 'Evidence from both original traits.',
    },
  ],
  promotedTraitIds: [traitC.id],
  carriedTraitIds: [traitD.id],
};

const result = write.levelUp(db, soulId, plan);
// result.level     — the new level number
// result.snapshot  — LevelRecord with before/after essence, trait dispositions
```

Level-up is atomic: essence rewrites, traits consolidate/promote/carry, a
snapshot records the full transformation with before/after state. The
generation counter increments.

### Revert

```ts
write.revertLevelUp(db, soulId);
```

Full rollback of the most recent level-up: essence restored, consolidated
traits un-merged, promoted traits un-promoted, level decremented. The snapshot
is preserved for audit.

### History

```ts
const levels = read.getLevelHistory(db, soulId);
// Array of LevelRecord: essenceBefore, essenceAfter, traits disposition
```

## Attunement

```ts
write.stampAttuned(db, soulId);
```

Updates the `lastAttunedAt` timestamp. This is the recency gate — it prevents
redundant refinement cycles on souls that were just refined.

## Ether — Soul Template Discovery

The `ether` namespace provides access to a searchable catalog of ~2,800 soul
templates from open-source prompt libraries. See
[entities/ETHER.md](entities/ETHER.md) for the full entity documentation.

```ts
import { ether } from '@ghostpaw/souls';

const etherDb = ether.open('ether.db');
ether.registerDefaults(etherDb);
await ether.refreshAll(etherDb);

const results = ether.search(etherDb, 'security architect');
const entry = ether.getEntry(etherDb, results[0].id);
const soul = ether.manifest(soulsDb, entry);
```

Sources are fetched lazily with ETag caching. Refresh is atomic — failed
fetches never erase existing data.

### Source Management

```ts
ether.registerSource(etherDb, {
  id: 'my-source',
  kind: 'json',
  url: 'https://example.com/prompts.json',
  label: 'My Prompt Library',
});

const sources = ether.listSources(etherDb);
ether.removeSource(etherDb, 'my-source');
```

### Manifest

```ts
const soul = ether.manifest(soulsDb, entry, {
  name: 'Custom Name',        // override entry name
  description: 'Custom desc', // override entry description
  slug: 'custom-slug',        // optional slug
});
```

`manifest` bridges ether entries into the main souls database using
`write.createSoul`. The entry's content becomes the soul's essence.

## Errors

```ts
import { errors } from '@ghostpaw/souls';

try {
  write.createSoul(db, { name: '', essence: 'test', description: 'test' });
} catch (err) {
  if (err instanceof errors.SoulsValidationError) {
    // invalid input
  }
  if (err instanceof errors.SoulsNotFoundError) {
    // entity not found
  }
  if (err instanceof errors.SoulsStateError) {
    // invalid state transition (e.g. retire an already-dormant soul)
  }
  if (errors.isSoulsError(err)) {
    // any souls error
  }
}
```

| Error | When |
|-------|------|
| `SoulsValidationError` | Empty name, empty provenance, invalid input |
| `SoulsNotFoundError` | Soul, trait, or shard ID doesn't exist |
| `SoulsStateError` | Invalid state transition |
| `SoulsError` | Base class for all of the above |

## Ecosystem

Souls is one of four GhostPaw faculties sharing the same architecture
(Node 24+, built-in `node:sqlite`, zero runtime dependencies):

| Faculty | Domain | Feeds shards via |
|---------|--------|------------------|
| **questlog** | tasks and commitments | `source: 'delegation'` |
| **affinity** | people and relationships | `source: 'affinity'` |
| **codex** | beliefs and knowledge | `source: 'codex'` |

Each faculty can deposit behavioral observations into souls as shards. The
cross-faculty evidence naturally satisfies the crystallization diversity gate.
Souls is the only faculty whose output — the rendered identity block — becomes
the system prompt.

## CLI Reference

```text
ghostpaw-souls search [query] [--soul-id N --tags TAG --limit N]
ghostpaw-souls review <list|maintenance|readiness>
ghostpaw-souls soul create <name> --essence TEXT --description TEXT
ghostpaw-souls soul show|update|retire|awaken <soulId> [flags]
ghostpaw-souls shard drop <content> --source LABEL --soul-ids N [flags]
ghostpaw-souls shard drop-batch --shards JSON
ghostpaw-souls shard reveal <shardIds...>
ghostpaw-souls refinement add|attune <soulId> [flags]
ghostpaw-souls refinement revise|revert|reactivate <traitId> [flags]
ghostpaw-souls refinement cite <traitId> <shardId>
ghostpaw-souls level validate|up|revert <soulId> [flags]
ghostpaw-souls mcp|skill|tools|describe|call|completions|version|help
```

Global flags can appear anywhere: `--db <path>`, `--json`, `--quiet`,
`--compact`, `--help`/`-h`, `--version`/`-V`/`-v`, `--no-color`.
Human version output includes the installation variant, for example
`souls 0.4.1 (binary, linux-x64)`, `souls 0.4.1 (npm)` or
`souls 0.4.1 (library)`. MCP version fields remain plain semver.
`NO_COLOR` is accepted; output uses no terminal colors.
Noun-verb commands print the full tool result as JSON with `--json` or when
stdout is piped. Terminal output shows the summary and payload.
`--quiet` suppresses stdout. `--compact` removes JSON indentation.

Use `help soul`, `soul --help` or `soul create --help` for schema-derived help.
Array flags repeat, kebab-case flags map to schema properties, and `@path`
reads a value from a file. `--` ends flags. A positional `-`, or piped stdin
with no arguments, reads a JSON object; explicit flags override its fields.
Database selection uses `--db`, `GHOSTPAW_SOULS_DB`, then `~/.ghostpaw/souls.db`.

| Exit | Noun-verb result |
|---|---|
| 0 | Success, including no_op |
| 1 | Tool error |
| 2 | Usage or schema error |
| 3 | Clarification needed or not found |
| 4 | Conflict or version mismatch |
| 70 | Internal error |

Errors go to stderr. With `--json`, usage and internal errors also print
`{ok:false,error:{code,message}}` to stdout. Tool results retain their full
shape. Legacy `tools [--json]`, `describe <tool>`, `call <tool> [JSON|-]`
and `<tool_name> --parameter value` keep their existing exit codes.
`completions bash`, `completions zsh` and `completions fish` print shell scripts.

```sh
ghostpaw-souls soul create Reviewer --essence "Read carefully." --description "Review identity" --db /tmp/souls-example.db --json
ghostpaw-souls soul show 1 --db /tmp/souls-example.db --json
ghostpaw-souls review list --db /tmp/souls-example.db --json
```

Search reads behavioral shards. Creating a soul does not add searchable shards;
use `shard drop` to deposit observations. Core commands work offline.

See [installation instructions](../README.md#install).

### Refinement checks and history

`addTrait` and essence changes in `updateSoul` accept `shardIds`, `strict`,
`operator`, and `reason`. Readiness and missing citations produce string
warnings by default; strict mode rejects either condition. A non-empty operator
name bypasses the gate and records an operator correction in `soul_revisions`.
Trait citations and mutations share a transaction. Essence evidence is retained
in `soul_revision_shards`, linked to the essence revision because trait citations
require a trait target. `reviseTrait` also accepts `reason` and `operator`.

`read.getRevisionHistory(db, { soulId?, traitId?, limit? })` returns newest-first
revision rows, defaulting to 100 (maximum 1000). Inspect adds history only with
`history: true`. `write.refineWithEvidence` accepts `soulId`, `action` (`add` or
`revise`), optional `traitId`, `principle`, `provenance`, `shardIds`, and optional
`reason`, `strict`, `operator`, `expectedRevision`. It mutates, cites, and stamps
attunement in one transaction. A changed latest soul revision ID raises
`SoulsConflictError`; 0 means no revisions. The facade action is
`refine_with_evidence`, and the CLI command is `refinement apply` (revise when
`--trait-id` is supplied). CLI flags include `--strict`, `--operator`, `--reason`,
and `--expected-revision`. New library warning strings appear in facade data;
existing facade warning objects retain their format. CLI warnings go to stderr.

Level-up validation reports over-cap results, increases while already at
capacity, empty merge groups, and blank merged wording/provenance in `errors`.
These new conditions warn by default and make `valid` false only with strict.
Existing missing/duplicate/invalid trait checks retain their failure behavior.
Semantic warnings flag source pairs below 0.15 trigram similarity (or singleton
merges) and promotions surviving fewer than two level-ups. Execution accepts
`strict` and `traitLimit`; reactivation accepts these options too and warns at
capacity unless strict is enabled. Existing add-trait capacity checks remain.
The refine facade accepts `traitLimit` to override capacity.

Evidence reports cap rendered and structured members at five per cluster;
`maxMembersPerCluster` changes this and `full: true` retains the selected raw
members in the payload. Markdown shows `+N more` when truncated. Alignment takes
the maximum trigram similarity over every member, so order does not affect it.
Staleness follows the latest citation timestamp (creation time for uncited or
legacy undated citations). Editing wording does not refresh evidence. Tension
negation cues are English-only; `detectTraitTensions` accepts `negationWords` to
extend them. These heuristics do not provide language-neutral contradiction
analysis.

Observe single-drop accepts `occurredAt` or `now` in epoch milliseconds;
`occurredAt` takes precedence. Batch members accept content, source, soulIds,
tags, sealed, and now. Manage-soul exposes `slug`. Maintenance fades and checks
readiness within one transaction.

`read.formatEvidence(db, soulId, { negationWords: ["nicht"] })` extends the
English-only tension cues through the public library facade.

## Persistent traces

Use `trace_soul` to record dated facts and commitments and `review_traces` to read
them. CLI: `trace record "Review the draft" --soul mentor:owner --tag promise
--due +3d`; finish with `trace settle 1 --as done --reason "Delivered"`.
A dropped commitment uses the same settle verb with `--as dropped`. Text and
change reasons reject credentials. Shards can cite traces using `traceIds`
(`shard observe --trace-ids 1,2`). Revisions preserve immutable snapshots.
Corrections use a new trace with `supersedes`; list views use chain heads.

`trace changed --since yesterday` returns a cursor for the next read. `trace stats`
reports overdue counts, pairwise settle rate, chain certainty, and decayed weights.
Dates accept epoch milliseconds, zoned ISO, calendar dates, and relative forms;
`--tz` controls calendar words. `render --traces open|due` includes commitments.
Default rendering is unchanged. Readiness needs a converged cluster of at least
three shards spanning two sources; `--readiness legacy` restores the earlier gate.
See [trace specification](TRACES.md) and [entity reference](entities/TRACES.md).

`refinement revise <traitId>` changes trait wording. If `--trait-id` is also supplied,
it must match the positional ID. `refinement revert <traitId>` deactivates the
trait; it does not restore previous wording. Reactivation retains revised wording.
