/**
 * Unit access to the transpiled OCaml core, below the published surface.
 * Each export only converts between JavaScript values and OCaml's lists, options and records.
 */
import type {
	ConsolidationSuggestion,
	CrystallizationCheckOptions,
	EvidenceCluster,
	EvidenceReport,
	LevelRecord,
	PromotionCandidate,
	ShardRecord,
	SoulRecord,
	SoulsDb,
	TraitRecord,
	TraitSignal,
	TraitTension,
} from '@ghostpaw/souls';
import type { JsonSchema } from '@ghostpaw/souls/mcp';

const load = (name: string) =>
	import(new URL(`../../_build/default/js/dist/js/${name}.js`, import.meta.url).href);
const [
	args,
	codec,
	command,
	config,
	db,
	ether,
	evidence,
	fault,
	grams,
	input,
	jsonSchema,
	level,
	moment,
	opening,
	readiness,
	schema,
	sha,
	shard,
	similar,
	skill,
	soul,
	tools,
	traceHelp,
	trait,
	version,
] = await Promise.all(
	[
		'args',
		'codec',
		'command',
		'config',
		'db',
		'ether',
		'evidence',
		'fault',
		'grams',
		'input',
		'json_schema',
		'level',
		'moment',
		'opening',
		'readiness',
		'schema',
		'sha256',
		'shard',
		'similar',
		'skill',
		'soul',
		'tools',
		'trace_help',
		'trait',
		'version',
	].map(load),
);

type ClusterAlignment = EvidenceCluster['alignment'];

type List<T> = 0 | { hd: T; tl: List<T> };
const toList = <T>(items: readonly T[]): List<T> =>
	items.reduceRight<List<T>>((tl, hd) => ({ hd, tl }), 0);
const toArray = <T>(list: List<T>): T[] => {
	const items: T[] = [];
	for (let rest = list; rest; rest = rest.tl) items.push(rest.hd);
	return items;
};

export const soulsVersion: string = version.current;
export const CliUsageError: new (message: string) => Error = fault.usage_error;
/** The core's own classes, which are not those of the bundle. */
export const SoulsNotFoundError: new (message: string) => Error = fault.not_found_error;
export const SoulsValidationError: new (message: string) => Error = fault.validation_error;

// Texts and times
export const sha256 = (text: string): string => sha.hex(text);
export const trigramSet = (text: string): Set<number> => new Set(grams.of_text(text));
export const trigramJaccard = (a: string, b: string): number => similar.texts(a, b);
export const clusterTexts = (texts: string[], threshold: number): number[][] =>
	toArray<List<number>>(similar.clusters(undefined, texts, threshold)).map(toArray);
export const parseCalendarTime = (
	value: string | number,
	field = 'timestamp',
	now = Date.now(),
	tz?: string,
): { timestamp: number } => ({
	timestamp:
		field === 'dueAt'
			? time(value, field, { now, tz: tz ?? 'UTC' })
			: moment.in_utc(input.moment(value), field, now, tz),
});
export const time = (
	value: string | number,
	field: string,
	context: { now?: number; tz?: string },
): number =>
	moment.resolve(
		input.moment(value),
		field === 'nextDue' ? 'dueAt' : field,
		input.context(context),
	);

// Rows and lookups
export interface SoulRow {
	id: number;
	name: string;
	slug: string | null;
	essence: string;
	description: string;
	level: number;
	created_at: number;
	updated_at: number;
	deleted_at: number | null;
	last_attuned_at: number | null;
}
export interface TraitRow {
	id: number;
	soul_id: number;
	principle: string;
	provenance: string;
	generation: number;
	status: string;
	merged_into: number | null;
	created_at: number;
	updated_at: number;
}
export interface LevelRow {
	id: number;
	soul_id: number;
	level: number;
	essence_before: string;
	essence_after: string;
	traits_consolidated: string;
	traits_promoted: string;
	traits_carried: string;
	traits_merged: string;
	created_at: number;
}
const unbacked = { ...evidence.defaults, is_full: true };
export const mapSoulRow = (row: SoulRow): SoulRecord => codec.soul(soul.of_row(row));
export const mapTraitRow = (row: TraitRow): TraitRecord => codec.trait(trait.of_row(row));
export const mapLevelRow = (row: LevelRow): LevelRecord => codec.level(level.of_row(row));
export const getSoulOrThrow = (connection: SoulsDb, id: number): SoulRecord =>
	codec.soul(soul.get(connection, id));
export const getTraitOrThrow = (connection: SoulsDb, id: number): TraitRecord =>
	codec.trait(trait.get(connection, id));
export const getShardOrThrow = (connection: SoulsDb, id: number): ShardRecord =>
	codec.shard(undefined, shard.get(connection, id));
export const resolveSoulReference = (connection: SoulsDb, reference: string): number =>
	soul.resolve(connection, reference);
export const withdrawShard = (
	connection: SoulsDb,
	id: number,
	options: { reason?: string; by?: number },
): ShardRecord =>
	codec.shard(undefined, shard.withdraw(options.reason, options.by, connection, id, Date.now()));

// Vocabulary and validation
export const TRAIT_STATUSES: string[] = toArray<number>(trait.statuses).map(trait.status_name);
export const DEFAULT_TRAIT_LIMIT: number = trait.default_limit;
export const assertSoulName = (name: string): void => soul.check_name(name);
export const assertSoulEssence = (essence: string): void => soul.check_essence(essence);
export const assertSoulDescription = (text: string): void => soul.check_description(text);
export const assertSlug = (slug: string): void => soul.check_slug(slug);
export const assertPrinciple = (principle: string): void => trait.check_principle(principle);
export const assertProvenance = (provenance: string): void => trait.check_provenance(provenance);
export const normalizeTag = (tag: string): string => shard.normalize_tag(tag);
export const normalizeTags = (tags: string[]): string[] =>
	toArray(shard.normalize_tags(toList(tags)));
export const validateInput = (declared: JsonSchema, value: unknown): string[] =>
	toArray(jsonSchema.validate(undefined, jsonSchema.of_json(declared), value));

// Evidence
const shardIn = (record: ShardRecord) => ({
	...record,
	created_at: record.createdAt,
	updated_at: record.updatedAt,
	is_faded: record.status === 'faded',
	is_sealed: record.sealed,
	soul_ids: toList(record.soulIds),
	trait_ids: toList(record.traitIds),
	tags: toList(record.tags),
});
const alignmentIn = (alignment: ClusterAlignment) =>
	alignment.kind === 'novel'
		? 0
		: { trait_id: alignment.traitId, similarity: alignment.similarity };
const clusterIn = (cluster: EvidenceCluster) => ({
	members: toList(cluster.members.map(shardIn)),
	size: cluster.totalMembers ?? cluster.members.length,
	weight: cluster.weight,
	source_diversity: cluster.sourceDiversity,
	freshness: cluster.avgFreshness,
	alignment: alignmentIn(cluster.alignment),
	shared_with: toList(
		cluster.sharedWith.map(({ soulId, shardCount }): [number, number] => [soulId, shardCount]),
	),
});
const signalIn = (signal: TraitSignal) => ({
	trait_id: signal.traitId,
	principle: signal.principle,
	tenure: signal.tenure,
	citations: signal.citationCount,
	density: signal.citationDensity,
	redundancy: signal.essenceRedundancy,
	is_stale: signal.stale,
	survived: signal.survivalCount,
});
const suggestionIn = ({ traitIds, principles, similarity }: ConsolidationSuggestion) => ({
	trait_ids: toList(traitIds),
	principles: toList(principles),
	similarity,
});
const candidateIn = ({ traitId, principle, score }: PromotionCandidate) => ({
	trait_id: traitId,
	principle,
	score,
});
const nothing = {
	soul_id: 0,
	pending: 0,
	clusters: 0,
	signals: 0,
	tensions: 0,
	consolidations: 0,
	promotions: 0,
	actions: 0,
	velocity: 0,
	backing: 0,
};
/** A part of a report, as the report shows it. */
const shown = (part: object): EvidenceReport => codec.evidence(unbacked, { ...nothing, ...part });

export const clusterShards = (
	shards: ShardRecord[],
	options: { threshold?: number } = {},
): EvidenceCluster[] =>
	shown({
		clusters: evidence.cluster(options.threshold, toList(shards.map(shardIn)), Date.now()),
	}).clusters;
export const computeClusterWeight = (members: ShardRecord[]): number =>
	clusterShards(members.map((member) => ({ ...member, content: 'the same' })))[0]?.weight as number;
export const computeTraitAlignment = (
	connection: SoulsDb,
	soulId: number,
	clusters: EvidenceCluster[],
): ClusterAlignment[] => {
	const aligned = evidence.aligned(connection, soulId);
	return shown({
		clusters: toList(
			clusters.map(clusterIn).map((cluster) => ({
				...cluster,
				alignment: evidence.alignment(aligned, cluster.members),
			})),
		),
	}).clusters.map((cluster) => cluster.alignment);
};
export const computeCrossSoulOverlap = (
	_: SoulsDb,
	soulId: number,
	clusters: EvidenceCluster[],
): EvidenceCluster['sharedWith'][] =>
	shown({
		clusters: toList(
			clusters.map(clusterIn).map((cluster) => ({
				...cluster,
				shared_with: evidence.sharing(soulId, cluster.members),
			})),
		),
	}).clusters.map((cluster) => cluster.sharedWith);
export const computeTraitSignals = (
	connection: SoulsDb,
	soulId: number,
	options: { staleDays?: number; now?: number } = {},
): TraitSignal[] =>
	shown({
		signals: evidence.signals(options.staleDays, connection, soulId, options.now ?? Date.now()),
	}).traitSignals;
export const detectTraitTensions = (
	signals: TraitSignal[],
	options: { negationWords?: string[] } = {},
): TraitTension[] =>
	shown({
		tensions: evidence.tensions(
			options.negationWords && toList(options.negationWords),
			toList(signals.map(signalIn)),
		),
	}).tensions;
export const suggestConsolidations = (
	signals: TraitSignal[],
	options: { threshold?: number } = {},
): ConsolidationSuggestion[] =>
	shown({
		consolidations: evidence.consolidations(options.threshold, toList(signals.map(signalIn))),
	}).consolidationSuggestions;
export const computePromotionCandidates = (signals: TraitSignal[]): PromotionCandidate[] =>
	shown({ promotions: evidence.promotions(toList(signals.map(signalIn))) }).promotionCandidates;
export const computeShardVelocity = (
	connection: SoulsDb,
	soulId: number,
	now = Date.now(),
): number => evidence.velocity(connection, soulId, now);
export const computeSuggestedActions = (basis: {
	traitSignals: TraitSignal[];
	clusters: EvidenceCluster[];
	consolidationSuggestions: ConsolidationSuggestion[];
	promotionCandidates: PromotionCandidate[];
	traitLimit?: number;
	redundancyThreshold?: number;
}): string[] =>
	toArray(
		evidence.actions(basis.traitLimit, basis.redundancyThreshold, {
			signals: toList(basis.traitSignals.map(signalIn)),
			clusters: toList(basis.clusters.map(clusterIn)),
			consolidations: toList(basis.consolidationSuggestions.map(suggestionIn)),
			promotions: toList(basis.promotionCandidates.map(candidateIn)),
		}),
	);
export const renderEvidenceMarkdown = (report: EvidenceReport): string =>
	evidence.markdown(
		{
			soul_id: report.soulId,
			pending: report.pendingCount,
			clusters: toList(report.clusters.map(clusterIn)),
			signals: toList(report.traitSignals.map(signalIn)),
			tensions: toList(
				report.tensions.map((tension) => ({
					trait_a: tension.traitIdA,
					trait_b: tension.traitIdB,
					principle_a: tension.principleA,
					principle_b: tension.principleB,
				})),
			),
			consolidations: toList(report.consolidationSuggestions.map(suggestionIn)),
			promotions: toList(report.promotionCandidates.map(candidateIn)),
			actions: toList(report.suggestedActions),
			velocity: report.shardVelocity,
			backing: 0,
		},
		evidence.defaults,
	);

export const resolveReadiness = (connection: SoulsDb, given?: string): string =>
	['converged', 'legacy'][config.resolve_readiness(connection, given)] as string;
export const checkCrystallizationForSoul = (
	connection: SoulsDb,
	soulId: number,
	options: CrystallizationCheckOptions = {},
) => {
	const found = readiness.check(connection, soulId, input.readiness(options));
	if (!found) return null;
	return { ...codec.ready([soulId, found]), ready: found.is_ready, reason: found.reason } as {
		ready: boolean;
		reason?: string;
		pendingCount: number;
		sourceDiversity: number;
		ageSpreadDays: number;
		clusterCount: number;
		priorityScore: number;
		convergedClusterCount?: number;
		largestClusterSize?: number;
		traceBackedCount?: number;
	};
};

// Storage
export const installSchema = (connection: SoulsDb): void => schema.install(connection);
export const schemaObjects: string[] = toArray(schema.objects);
export const withTransaction = <T>(connection: SoulsDb, run: () => T): T =>
	db.transaction(connection, run);
export const openEther = (path: string): SoulsDb => ether.open_(path);
export const openSoulsDb = async (path: string): Promise<SoulsDb> =>
	opening.open_(undefined, path).db;
export const resolveSoulsDbPath = (flag?: string): string => opening.resolve(flag);

// Tools, arguments and documents
interface CoreTool {
	name: string;
	schema: { json: object };
	is_read_only: boolean;
}
interface CoreCommand {
	tool: CoreTool;
	path: List<string>;
	fixed: List<[string, unknown]>;
}
const surfaceTool = (tool: CoreTool) => ({
	name: tool.name,
	readOnly: tool.is_read_only,
	inputSchema: tool.schema.json as JsonSchema & { type: 'object' },
});
/** The tools as the command line has them, and as the MCP server offers them. */
export const soulsSurfaceTools = toArray<CoreTool>(command.tools).map(surfaceTool);
export const soulsMcpSurfaceTools = toArray<CoreTool>(tools.all).map(surfaceTool);
export const cliShorthands = ['soul list', 'shard add', 'shard observe'];
export const cliCommands = () =>
	toArray<CoreCommand>(command.all).map(({ tool, path, fixed }) => ({
		tool: surfaceTool(tool),
		path: toArray(path).join(' '),
		fixed: Object.fromEntries(toArray(fixed)),
	}));
export const traceCliHelp = (bin: string, verb?: string): string | undefined =>
	verb === undefined ? traceHelp.overview(bin) : traceHelp.of_verb(bin, verb);
export const schemaRows = (declared: JsonSchema) =>
	toArray<{ name: string; kind: string; is_required: boolean; description: string }>(
		skill.rows(undefined, jsonSchema.of_json(declared)),
	).map((row) => ({ ...row, required: row.is_required }));
export const renderSkillMarkdown = (): string => skill.$$document();

export interface CliArgument {
	name: string;
	type: 'string' | 'number' | 'integer' | 'boolean' | 'json' | 'array';
	description?: string;
	enum?: unknown[];
	required?: boolean;
	variadic?: boolean;
	file?: boolean;
}
interface CliSpec {
	command: string;
	flags?: CliArgument[];
	positionals?: CliArgument[];
}
const argumentIn = (argument: CliArgument) => {
	const kinds = ['string', 'number', 'integer', 'boolean', 'json'];
	const kind = kinds.indexOf(argument.type);
	return {
		name: argument.name,
		kind: argument.type === 'array' ? { _0: 0 } : kind,
		shown: argument.type,
		description: argument.description ?? '',
		enum: toList(argument.enum ?? []),
		is_required: argument.required ?? false,
		is_variadic: argument.variadic ?? false,
		is_file: argument.file ?? false,
	};
};
const specIn = ({ command: name, flags = [], positionals = [] }: CliSpec) => ({
	command: name,
	about: '',
	flags: toList(flags.map(argumentIn)),
	positionals: toList(positionals.map(argumentIn)),
});
export const parseCliArgs = (argv: string[], spec: CliSpec): Record<string, unknown> =>
	Object.fromEntries(toArray<[string, unknown]>(args.parse(toList(argv), specIn(spec))));
export const renderCliHelp = (spec: CliSpec): string => args.help(specIn(spec));
export const readFileValue = (raw: string, name: string): string => args.read_value(raw, name);
