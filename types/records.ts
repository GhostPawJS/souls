/** The records that the library reads and writes. */

export interface CrystallizationCheckOptions {
	readiness?: 'converged' | 'legacy' | undefined;
	minClusterSize?: number | undefined;
	minSourceDiversity?: number | undefined;
	minSpreadDays?: number | undefined;
	crystallizationThreshold?: number | undefined;
	clusterThreshold?: number | undefined;
	shardExpiryDays?: number | undefined;
	now?: number | undefined;
}

export interface CrystallizationCheckResult {
	convergedClusterCount?: number;
	largestClusterSize?: number;
	traceBackedCount?: number;
	ready: boolean;
	reason?: string;
	pendingCount: number;
	sourceDiversity: number;
	ageSpreadDays: number;
	clusterCount: number;
	priorityScore: number;
}

export interface EvidenceGateOptions extends CrystallizationCheckOptions {
	strict?: boolean | undefined;
	shardIds?: number[] | undefined;
	operator?: string | undefined;
	reason?: string | undefined;
	now?: number | undefined;
}

export interface SoulRecord {
	externalId?: string | null;
	warnings?: string[] | undefined;
	id: number;
	name: string;
	slug: string | null;
	essence: string;
	description: string;
	level: number;
	createdAt: number;
	updatedAt: number;
	deletedAt: number | null;
	lastAttunedAt: number | null;
	isDormant: boolean;
}

export interface CreateSoulInput {
	externalId?: string | null | undefined;
	name: string;
	essence: string;
	description: string;
	slug?: string | null | undefined;
	now?: number | undefined;
}

export interface UpdateSoulInput extends EvidenceGateOptions {
	externalId?: string | null | undefined;
	name?: string | undefined;
	slug?: string | null | undefined;
	essence?: string | undefined;
	description?: string | undefined;
	now?: number | undefined;
}

export interface AwakenSoulOptions {
	name?: string | undefined;
	now?: number | undefined;
}

export interface RenderSoulOptions {
	traces?: 'open' | 'due' | undefined;
	order?: 'citations' | 'density' | undefined;
	now?: number | undefined;
	includeProvenance?: boolean | undefined;
}

export interface LevelRecord {
	id: number;
	soulId: number;
	level: number;
	essenceBefore: string;
	essenceAfter: string;
	traitsConsolidated: number[];
	traitsPromoted: number[];
	traitsCarried: number[];
	traitsMerged: number[];
	createdAt: number;
}

export interface ConsolidationGroup {
	sourceTraitIds: number[];
	mergedPrinciple: string;
	mergedProvenance: string;
}

export interface LevelUpPlan {
	newEssence: string;
	consolidations: ConsolidationGroup[];
	promotedTraitIds: number[];
	carriedTraitIds: number[];
}

export interface LevelUpResult {
	warnings?: string[];
	level: number;
	snapshot: LevelRecord;
}

export interface LevelUpValidationError {
	missingTraitIds: number[];
	duplicateTraitIds: number[];
	invalidTraitIds: number[];
}

export interface LevelUpWarning {
	kind: 'weak_consolidation' | 'premature_promotion';
	traitIds: number[];
	message: string;
}

export interface ValidationResult {
	traceBackedCount?: {
		traitId: number;
		count: number;
	}[];
	valid: true;
	warnings?: string[];
	errors?: string[];
}

export interface ValidationFailure {
	traceBackedCount?: {
		traitId: number;
		count: number;
	}[];
	valid: false;
	warnings?: string[];
	errors?: string[];
	error: LevelUpValidationError;
}

export type TraceState = 'open' | 'done' | 'dropped';

export type TraceRole = 'owner' | 'counterpart' | 'subject';

export type TraceTime = string | number;

export interface TraceLinkInput {
	soulId: number;
	role: TraceRole | 0 | 1 | 2;
}

export interface TraceLink {
	name?: string;
	slug?: string;
	soulId: number;
	role: TraceRole;
	createdAt: number;
}

export interface Trace {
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
}

export interface TraceOptions {
	now?: TraceTime | undefined;
	tz?: string | undefined;
}

export interface RecordTraceInput extends TraceOptions {
	import?: boolean;
	updatedAt?: TraceTime;
	mergedFrom?: number[];
	settle?: {
		as: 'done' | 'dropped';
		reason: string;
		at?: TraceTime;
	};
	text: string;
	souls: TraceLinkInput[];
	tags?: string[];
	weight?: number | null;
	createdAt?: TraceTime;
	dueAt?: TraceTime | null;
	supersedes?: number | null | undefined;
	reason?: string;
}

export interface ReviseTraceInput extends TraceOptions {
	mergedFrom?: number[];
	text?: string;
	dueAt?: TraceTime | null;
	weight?: number | null;
	supersedes?: number | null | undefined;
	reason: string;
}

export interface ListTracesOptions extends TraceOptions {
	tags?: string[];
	all?: boolean;
	excludeTags?: string[];
	tagPrefix?: string;
	soulId?: number;
	role?: TraceRole | 0 | 1 | 2;
	state?: TraceState;
	tag?: string;
	dueBefore?: TraceTime;
	query?: string;
	includeSuperseded?: boolean;
	includeRetired?: boolean;
	limit?: number;
	offset?: number;
}

export declare const SHARD_STATUSES: readonly ['pending', 'faded'];

export type ShardStatus = (typeof SHARD_STATUSES)[number];

export interface ShardRecord {
	withdrawnAt?: number;
	withdrawalReason?: string;
	supersededBy?: number;
	traces?: {
		id: number;
		state: TraceState;
	}[];
	insertedAt?: number | null;
	occurredAt?: number | null;
	idempotencyKey?: string | null;
	ref?: string | null;
	id: number;
	content: string;
	source: string;
	status: ShardStatus;
	sealed: boolean;
	soulIds: number[];
	traitIds: number[];
	tags: string[];
	createdAt: number;
	updatedAt: number;
}

export interface DropShardInput {
	tz?: string | undefined;
	traceIds?: number[] | undefined;
	occurredAt?: number | string | undefined;
	idempotencyKey?: string | undefined;
	ref?: string | undefined;
	content: string;
	source: string;
	soulIds: number[];
	tags?: string[] | undefined;
	sealed?: boolean | undefined;
	now?: number | undefined;
}

export interface DropShardResult {
	duplicate?: boolean;
	shard: ShardRecord;
	crystallizationTriggers: number[];
}

export interface DropShardsResult {
	results?: DropShardResult[];
	shards: ShardRecord[];
	crystallizationTriggers: number[];
}

export type ShardFilterStatus = 'pending' | 'sealed' | 'faded' | 'all';

export interface ShardPage {
	items: ShardRecord[];
	total: number;
	hasMore: boolean;
}

export interface ShardListOptions {
	status?: ShardFilterStatus | undefined;
	offset?: number | undefined;
	soulId?: number | undefined;
	source?: string | undefined;
	tags?: string[] | undefined;
	limit?: number | undefined;
	shardExpiryDays?: number | undefined;
	now?: number | undefined;
}

export interface SearchShardsOptions extends ShardListOptions {
	soulId?: number | undefined;
	limit?: number | undefined;
	shardExpiryDays?: number | undefined;
	now?: number | undefined;
}

export interface ShardCountRecord {
	soulId: number;
	pendingCount: number;
}

export interface TagCountRecord {
	tag: string;
	count: number;
}

export interface CrystallizationRecord {
	convergedClusterCount?: number;
	largestClusterSize?: number;
	traceBackedCount?: number;
	soulId: number;
	pendingCount: number;
	sourceDiversity: number;
	ageSpreadDays: number;
	clusterCount: number;
	priorityScore: number;
}

export type TraitAlignment =
	| {
			kind: 'reinforcing';
			traitId: number;
			similarity: number;
	  }
	| {
			kind: 'novel';
	  };

export interface CrossSoulOverlap {
	soulId: number;
	shardCount: number;
}

export interface EvidenceCluster {
	totalMembers?: number | undefined;
	members: ShardRecord[];
	weight: number;
	sourceDiversity: number;
	avgFreshness: number;
	alignment: TraitAlignment;
	sharedWith: CrossSoulOverlap[];
}

export interface PromotionCandidate {
	traitId: number;
	principle: string;
	score: number;
}

export interface TraitSignal {
	traitId: number;
	principle: string;
	tenure: number;
	citationCount: number;
	citationDensity: number;
	essenceRedundancy: number;
	stale: boolean;
	survivalCount: number;
}

export interface TraitTension {
	traitIdA: number;
	traitIdB: number;
	principleA: string;
	principleB: string;
	description: string;
}

export interface ConsolidationSuggestion {
	traitIds: number[];
	principles: string[];
	similarity: number;
}

export interface EvidenceReport {
	soulId: number;
	pendingCount: number;
	clusters: EvidenceCluster[];
	traitSignals: TraitSignal[];
	tensions: TraitTension[];
	consolidationSuggestions: ConsolidationSuggestion[];
	promotionCandidates: PromotionCandidate[];
	suggestedActions: string[];
	shardVelocity: number;
	renderedMarkdown: string;
}

export interface FormatEvidenceOptions {
	negationWords?: string[] | undefined;
	maxMembersPerCluster?: number | undefined;
	full?: boolean | undefined;
	clusterThreshold?: number | undefined;
	tags?: string[] | undefined;
	query?: string | undefined;
	shardExpiryDays?: number | undefined;
	staleDays?: number | undefined;
	now?: number | undefined;
}

export interface MaintenanceOptions extends CrystallizationCheckOptions {
	fadeCitationThreshold?: number | undefined;
}

export interface MaintenanceResult {
	fadedShardCount: number;
	readySouls: CrystallizationRecord[];
}

export interface RenderPublicationOptions {
	traces?: 'open' | 'due' | undefined;
	order?: 'citations' | 'density' | undefined;
	now?: number | undefined;
	includeProvenance?: boolean | undefined;
	budget?: number | undefined;
	into?: string | undefined;
	marker?: string | undefined;
	expectHash?: string | undefined;
}

export interface RevisionRecord {
	id: number;
	entity: 'trait' | 'essence';
	entityId: number;
	soulId: number;
	oldText: string | null;
	newText: string;
	reason: string | null;
	operator: string | null;
	createdAt: number;
	shardIds?: number[];
	traceIds?: number[];
}

export interface SourceCountRecord {
	source: string;
	count: number;
}

export declare const TRAIT_STATUSES: readonly ['active', 'consolidated', 'promoted', 'reverted'];

export type TraitStatus = (typeof TRAIT_STATUSES)[number];

export interface TraitRecord {
	warnings?: string[] | undefined;
	id: number;
	soulId: number;
	principle: string;
	provenance: string;
	generation: number;
	status: TraitStatus;
	mergedInto: number | null;
	createdAt: number;
	updatedAt: number;
}

export interface AddTraitInput extends EvidenceGateOptions {
	principle: string;
	provenance: string;
	now?: number | undefined;
}

export interface ReviseTraitInput {
	shardIds?: number[] | undefined;
	reason?: string | undefined;
	operator?: string | undefined;
	principle?: string | undefined;
	provenance?: string | undefined;
	now?: number | undefined;
}

export interface ListTraitsOptions {
	status?: TraitStatus | undefined;
	generation?: number | undefined;
}

export interface SoulProfile {
	convergedClusterCount?: number;
	largestClusterSize?: number;
	traceBackedCount?: number;
	soul: SoulRecord;
	activeTraits: TraitRecord[];
	activeTraitCount: number;
	traitLimit: number;
	atCapacity: boolean;
	pendingShardCount: number;
	crystallizationReady: boolean;
	readinessReason?: string;
	health: number;
	freshness: number;
	headroom: number;
	evidenceRatio: number;
}

export interface GetSoulProfileOptions extends CrystallizationCheckOptions {
	traitLimit?: number | undefined;
}

export interface RefineWithEvidenceInput extends EvidenceGateOptions {
	soulId: number;
	action: 'add' | 'revise';
	traitId?: number | undefined;
	principle: string;
	provenance: string;
	shardIds: number[];
	expectedRevision?: number | undefined;
	traitLimit?: number | undefined;
}
