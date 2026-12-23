/** The `read` namespace: queries. */
import type { SoulsDb } from './database.ts';
import type {
	CrystallizationCheckOptions,
	CrystallizationRecord,
	EvidenceReport,
	FormatEvidenceOptions,
	GetSoulProfileOptions,
	LevelRecord,
	LevelUpPlan,
	ListTracesOptions,
	ListTraitsOptions,
	MaintenanceOptions,
	MaintenanceResult,
	RenderPublicationOptions,
	RenderSoulOptions,
	RevisionRecord,
	SearchShardsOptions,
	ShardCountRecord,
	ShardListOptions,
	ShardPage,
	ShardRecord,
	SoulProfile,
	SoulRecord,
	SourceCountRecord,
	TagCountRecord,
	Trace,
	TraceLink,
	TraceState,
	TraceTime,
	TraitRecord,
	ValidationFailure,
	ValidationResult,
} from './records.ts';

declare function getSoulsConfig(db: SoulsDb): Record<string, string>;

declare function resolveStrict(db: SoulsDb, strict?: boolean): boolean;

declare function getLevelHistory(db: SoulsDb, soulId: number): LevelRecord[];

declare function validateLevelUpPlan(
	db: SoulsDb,
	soulId: number,
	plan: LevelUpPlan,
	options?: {
		strict?: boolean;
		traitLimit?: number;
	},
): ValidationResult | ValidationFailure;

/**
 * One-call maintenance cycle:
 * 1. Fade exhausted shards (cited by fadeCitationThreshold distinct traits)
 * 2. Return crystallization readiness for all active souls
 *
 * The consumer runs this on a schedule (or before each refinement check).
 * Zero tokens. Sub-millisecond for typical databases.
 */
declare function runMaintenance(db: SoulsDb, options?: MaintenanceOptions): MaintenanceResult;

declare function renderPublication(
	db: SoulsDb,
	soulId: number,
	options?: RenderPublicationOptions,
): {
	text: string;
	block: string;
	trimmed: {
		traitIds: number[];
		essenceChars: number;
	};
	current: string;
	exists: boolean;
};

declare function diffSoul(
	db: SoulsDb,
	soulId: number,
	file: string,
	marker?: string,
	content?: string,
): {
	same: boolean;
	markerFound: boolean;
	added: string[];
	removed: string[];
	lines: string[];
};

declare function getRevisionHistory(
	db: SoulsDb,
	options?: {
		soulId?: number;
		traitId?: number;
		limit?: number;
	},
): RevisionRecord[];

declare function crystallizationReadiness(
	db: SoulsDb,
	options?: CrystallizationCheckOptions,
): CrystallizationRecord[];

declare function formatEvidence(
	db: SoulsDb,
	soulId: number,
	options?: FormatEvidenceOptions,
): EvidenceReport;

declare function listShards(db: SoulsDb, options?: ShardListOptions): ShardRecord[];

declare function listShardsPage(db: SoulsDb, options?: ShardListOptions): ShardPage;

declare function pendingShardCount(db: SoulsDb, soulId: number): number;

declare function searchShards(
	db: SoulsDb,
	query: string,
	options?: SearchShardsOptions,
): ShardRecord[];

declare function searchShardsPage(
	db: SoulsDb,
	query: string,
	options?: SearchShardsOptions,
): ShardPage;

declare function shardCountsBySource(db: SoulsDb, soulId?: number): SourceCountRecord[];

declare function shardCountsByTag(db: SoulsDb, soulId?: number): TagCountRecord[];

declare function shardCountsPerSoul(db: SoulsDb): ShardCountRecord[];

declare function getSoulByExternalId(db: SoulsDb, externalId: string): SoulRecord | undefined;

declare function getSoul(db: SoulsDb, id: number): SoulRecord | undefined;

declare function getSoulByName(db: SoulsDb, name: string): SoulRecord | undefined;

/**
 * Returns the full state picture for one soul in a single call:
 * record, active traits, capacity state, pending shard count,
 * crystallization readiness, and a composite health score.
 *
 * health = (1 - avgStaleness) × (1 - activeCount/traitLimit) × min(1, pendingCount/crystallizationThreshold)
 * Range 0..1. Combines trait freshness, capacity headroom, and evidence availability.
 */
declare function getSoulProfile(
	db: SoulsDb,
	soulId: number,
	options?: GetSoulProfileOptions,
): SoulProfile;

declare function listDormantSouls(db: SoulsDb): SoulRecord[];

declare function listSouls(db: SoulsDb): SoulRecord[];

declare function renderSoul(db: SoulsDb, id: number, options?: RenderSoulOptions): string;

declare function changedSince(
	db: SoulsDb,
	since: TraceTime,
	options?: ListTracesOptions,
): {
	traces: Trace[];
	total: number;
	truncated: boolean;
	next: number | null;
	shards: {
		[k: string]: unknown;
	}[];
	revisions: unknown[];
	levelUps: unknown[];
	attunements: {
		[k: string]: unknown;
	}[];
	newlyDue: Trace[];
	cursor: number;
	since: number;
};

declare function dueTraces(
	db: SoulsDb,
	options?: ListTracesOptions & {
		within?: string | number;
	},
): Trace[];

declare function getTrace(db: SoulsDb, id: number): Trace | null;

declare function listTraces(
	db: SoulsDb,
	options?: ListTracesOptions,
): {
	traces: Trace[];
	total: number;
	truncated: boolean;
	next: number | null;
};

declare function searchTraces(
	db: SoulsDb,
	options: ListTracesOptions & {
		query: string;
	},
): {
	traces: {
		rank: number | null;
		id: number;
		text: string;
		state: TraceState;
		weight: number | null;
		createdAt: number;
		updatedAt: number;
		dueAt: number | null;
		settledAt: number | null;
		settleReason: string | null;
		supersedes: number | null;
		mergedFrom?: number[];
		revision: number;
		souls: TraceLink[];
		tags: string[];
	}[];
	total: number;
	truncated: boolean;
	next: number | null;
	mode: 'substring' | 'fts';
};

declare function traceChain(
	db: SoulsDb,
	id: number,
): {
	traces: Trace[];
	certainty: number | null;
};

interface TraceRevision {
	id: number;
	traceId: number;
	revision: number;
	kind: string;
	snapshot: Trace;
	reason: string | null;
	createdAt: number;
}

declare function traceHistory(db: SoulsDb, id: number): TraceRevision[];

declare function traceStats(
	db: SoulsDb,
	options?: ListTracesOptions & {
		soulId?: number;
		withSoulId?: number;
		halfLifeDays?: number;
		includeRetired?: boolean;
	},
): {
	overdueBySoul: {
		soulId: number;
		count: number;
		owner: number;
		counterpart: number;
		subject: number;
	}[];
	promiseSettleRateTagged: number | null;
	promiseSettleRateTaggedDetails: {
		done: number;
		dropped: number;
		overdueOpen: number;
		rate: number | null;
	};
	headsTotal: number;
	headsTruncated: boolean;
	weightsTotal: number;
	weightsTruncated: boolean;
	overdue: {
		soulId: number;
		count: number;
	}[];
	promiseSettleRate: number | null;
	promiseSettleRateDetails: {
		done: number;
		dropped: number;
		overdueOpen: number;
		rate: number | null;
	};
	chains: {
		id: number;
		certainty: number | null;
	}[];
	weights: {
		id: number;
		weight: number;
	}[];
};

declare function traceTablesExist(db: SoulsDb): boolean;

declare function countActiveTraits(db: SoulsDb, soulId: number): number;

declare function getTrait(db: SoulsDb, id: number): TraitRecord | undefined;

declare function getTraitLimit(options?: { traitLimit?: number }): number;

declare function listTraits(
	db: SoulsDb,
	soulId: number,
	options?: ListTraitsOptions,
): TraitRecord[];

export {
	changedSince,
	countActiveTraits,
	crystallizationReadiness,
	diffSoul,
	dueTraces,
	formatEvidence,
	getLevelHistory,
	getRevisionHistory,
	getSoul,
	getSoulByExternalId,
	getSoulByName,
	getSoulProfile,
	getSoulsConfig,
	getTrace,
	getTrait,
	getTraitLimit,
	listDormantSouls,
	listShards,
	listShardsPage,
	listSouls,
	listTraces,
	listTraits,
	pendingShardCount,
	renderPublication,
	renderSoul,
	resolveStrict,
	runMaintenance,
	searchShards,
	searchShardsPage,
	searchTraces,
	shardCountsBySource,
	shardCountsByTag,
	shardCountsPerSoul,
	traceChain,
	traceHistory,
	traceStats,
	traceTablesExist,
	validateLevelUpPlan,
};
