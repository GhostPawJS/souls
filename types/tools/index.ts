/** The `tools` namespace: structured, validated tools for language models. */
import type { SoulsDb } from '../database.ts';
import type { getRevisionHistory, getSoulProfile } from '../read.ts';
import type {
	CrystallizationRecord,
	DropShardInput,
	DropShardsResult,
	EvidenceReport,
	LevelUpPlan,
	LevelUpResult,
	ListTracesOptions,
	MaintenanceResult,
	RecordTraceInput,
	ShardFilterStatus,
	ShardRecord,
	SoulProfile,
	SoulRecord,
	Trace,
	TraceRole,
	TraceTime,
	TraitRecord,
	ValidationFailure,
	ValidationResult,
} from '../records.ts';
import type { compactTraces } from '../write.ts';

type ToolEntityKind = 'soul' | 'trait' | 'shard' | 'level' | 'trace';

type ToolOutcomeKind = 'success' | 'no_op' | 'needs_clarification' | 'error';

type ToolErrorCode =
	| 'conflict'
	| 'clarification_needed'
	| 'invalid_input'
	| 'invalid_state'
	| 'not_found'
	| 'system_error';

type ToolErrorKind = 'domain' | 'protocol' | 'system';

type ToolWarningCode = 'empty_result' | 'partial_match' | 'capacity_warning' | 'unchanged';

type ToolClarificationCode = 'ambiguous_action' | 'ambiguous_target' | 'missing_required_choice';

type ToolNextStepHintKind = 'ask_user' | 'inspect_item' | 'review_view' | 'retry_with' | 'use_tool';

interface ToolEntityRef {
	kind: ToolEntityKind;
	id: number;
	title?: string | undefined;
}

interface ToolWarning {
	code: ToolWarningCode;
	message: string;
}

interface ToolNextStepHint {
	kind: ToolNextStepHintKind;
	message: string;
	tool?: string | undefined;
	suggestedInput?: Record<string, unknown> | undefined;
}

interface ToolBaseResult {
	ok: boolean;
	outcome: ToolOutcomeKind;
	summary: string;
	entities: ToolEntityRef[];
	warnings?: ToolWarning[] | undefined;
	next?: ToolNextStepHint[] | undefined;
}

interface ToolSuccess<TData = unknown> extends ToolBaseResult {
	ok: true;
	outcome: 'success' | 'no_op';
	data: TData;
}

interface ToolNeedsClarification extends ToolBaseResult {
	ok: false;
	outcome: 'needs_clarification';
	clarification: {
		code: ToolClarificationCode;
		question: string;
		missing: string[];
	};
}

interface ToolFailure extends ToolBaseResult {
	ok: false;
	outcome: 'error';
	error: {
		kind: ToolErrorKind;
		code: ToolErrorCode;
		message: string;
		recovery?: string | undefined;
		details?: Record<string, unknown> | undefined;
	};
}

type ToolResult<TData = unknown> = ToolFailure | ToolNeedsClarification | ToolSuccess<TData>;

interface ToolResultOptions {
	entities?: ToolEntityRef[] | undefined;
	next?: ToolNextStepHint[] | undefined;
	warnings?: ToolWarning[] | undefined;
}

declare function toolWarning(code: ToolWarningCode, message: string): ToolWarning;

declare function toolSuccess<TData>(
	summary: string,
	data: TData,
	options?: ToolResultOptions,
): ToolSuccess<TData>;

declare function toolNoOp<TData>(
	summary: string,
	data: TData,
	options?: ToolResultOptions,
): ToolSuccess<TData>;

declare function toolNeedsClarification(
	code: ToolClarificationCode,
	question: string,
	missing: string[],
	options?: ToolResultOptions,
): ToolNeedsClarification;

declare function toolFailure(
	kind: ToolErrorKind,
	code: ToolErrorCode,
	summary: string,
	message: string,
	options?: ToolResultOptions,
): ToolFailure;

type JsonSchemaType = 'array' | 'boolean' | 'integer' | 'number' | 'object' | 'string' | 'null';

interface JsonSchema {
	type?: JsonSchemaType | undefined;
	description?: string | undefined;
	properties?: Record<string, JsonSchema> | undefined;
	required?: string[] | undefined;
	items?: JsonSchema | undefined;
	enum?: readonly (string | number | boolean)[] | undefined;
	oneOf?: readonly JsonSchema[] | undefined;
}

type ToolSideEffects = 'none' | 'writes_state';

type ToolInputDescriptions = Record<string, string>;

type ToolOutputDescription = string;

type ToolEntityKindSet = readonly ('soul' | 'trait' | 'shard' | 'level' | 'trace')[];

interface SoulsToolDefinition<TInput = Record<string, unknown>, TOutput = unknown> {
	name: string;
	description: string;
	whenToUse: string;
	whenNotToUse: string;
	sideEffects: ToolSideEffects;
	readOnly: boolean;
	supportsClarification: boolean;
	targetKinds: ToolEntityKindSet;
	inputDescriptions: ToolInputDescriptions;
	outputDescription: ToolOutputDescription;
	inputSchema: JsonSchema;
	handler: {
		bivarianceHack(db: SoulsDb, input: TInput): ToolResult<TOutput>;
	}['bivarianceHack'];
}

type ToolDefinitionRegistry = readonly SoulsToolDefinition<any, any>[];

declare function defineSoulsTool<TInput, TOutput>(
	tool: SoulsToolDefinition<TInput, TOutput>,
): SoulsToolDefinition<TInput, TOutput>;

declare function stringSchema(description: string): JsonSchema;

declare function numberSchema(description: string): JsonSchema;

declare function integerSchema(description: string): JsonSchema;

declare function booleanSchema(description: string): JsonSchema;

declare function arraySchema(items: JsonSchema, description: string): JsonSchema;

declare function objectSchema(
	properties: Record<string, JsonSchema>,
	required?: string[],
	description?: string,
): JsonSchema;

declare function enumSchema(values: readonly string[], description: string): JsonSchema;

declare function oneOfSchema(schemas: readonly JsonSchema[], description: string): JsonSchema;

declare function nullableStringSchema(description: string): JsonSchema;

declare function integerArraySchema(description: string): JsonSchema;

declare function stringArraySchema(description: string): JsonSchema;

interface InspectSoulsItemToolData {
	profile: SoulProfile;
	history?: ReturnType<typeof getRevisionHistory>;
	reviews?: Record<string, unknown>[];
	renderedIdentity: string;
	evidence?: EvidenceReport | undefined;
}

type InspectSoulsItemToolResult = ToolResult<InspectSoulsItemToolData>;

declare function inspectSoulsItemToolHandler(
	db: SoulsDb,
	rawInput: {
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		soulId: number | string;
		history?: boolean | undefined;
		full?: boolean | undefined;
		maxMembersPerCluster?: number | undefined;
		includeEvidence?: boolean | undefined;
		includeProvenance?: boolean | undefined;
		order?: 'citations' | 'density' | undefined;
	},
): InspectSoulsItemToolResult;

declare const inspectSoulsItemTool: SoulsToolDefinition<
	{
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		soulId: number | string;
		history?: boolean | undefined;
		full?: boolean | undefined;
		maxMembersPerCluster?: number | undefined;
		includeEvidence?: boolean | undefined;
		includeProvenance?: boolean | undefined;
		order?: 'citations' | 'density' | undefined;
	},
	InspectSoulsItemToolData
>;

interface LevelUpSoulExecuteData {
	warnings?: string[];
	result: LevelUpResult;
	soulId: number;
}

interface LevelUpSoulRevertData {
	warnings?: string[];
	soulId: number;
}

type LevelUpValidationData = ValidationResult | ValidationFailure;

interface LevelUpReadinessData {
	warnings?: string[];
	ready: boolean;
	blockers: string[];
	profile: ReturnType<typeof getSoulProfile>;
}

type LevelUpSoulToolData =
	| LevelUpSoulExecuteData
	| LevelUpSoulRevertData
	| LevelUpValidationData
	| LevelUpReadinessData;

type LevelUpSoulToolResult = ToolResult<LevelUpSoulToolData>;

declare function levelUpSoulToolHandler(
	db: SoulsDb,
	rawInput: {
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		action: 'execute' | 'revert' | 'validate';
		soulId: number | string;
		strict?: boolean | undefined;
		traitLimit?: number | undefined;
		plan?: LevelUpPlan | undefined;
	},
): LevelUpSoulToolResult;

declare const levelUpSoulTool: SoulsToolDefinition<
	{
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		action: 'execute' | 'revert' | 'validate';
		soulId: number | string;
		strict?: boolean | undefined;
		traitLimit?: number | undefined;
		plan?: LevelUpPlan | undefined;
	},
	LevelUpSoulToolData
>;

interface ManageSoulToolData {
	warnings?: string[] | undefined;
	soul: SoulRecord;
}

type ManageSoulToolResult = ToolResult<ManageSoulToolData>;

interface ManageConfigData {
	config: Record<string, string>;
}

type ManageResult = ToolResult<ManageSoulToolData | ManageConfigData>;

interface ManageSoulInput {
	action: 'create' | 'update' | 'retire' | 'awaken' | 'config_set' | 'config_get' | 'config_list';
	externalId?: string | undefined;
	key?: string | undefined;
	value?: string | undefined;
	name?: string | undefined;
	slug?: string | undefined;
	minSourceDiversity?: number | undefined;
	readiness?: 'converged' | 'legacy' | undefined;
	minClusterSize?: number | undefined;
	minSpreadDays?: number | undefined;
	strict?: boolean | undefined;
	operator?: string | undefined;
	reason?: string | undefined;
	shardIds?: number[] | undefined;
	essence?: string | undefined;
	description?: string | undefined;
	soulId?: number | string | undefined;
}

declare function manageSoulToolHandler(
	db: SoulsDb,
	input: ManageSoulInput & {
		action: 'create' | 'update' | 'retire' | 'awaken';
	},
): ManageSoulToolResult;

declare function manageSoulToolHandler(db: SoulsDb, input: ManageSoulInput): ManageResult;

declare const manageSoulTool: SoulsToolDefinition<
	ManageSoulInput,
	ManageSoulToolData | ManageConfigData
>;

interface ObserveSoulDropData {
	duplicate?: boolean;
	shardId: number;
	shard: ShardRecord;
	crystallizationTriggers: number[];
}

interface ObserveSoulBatchData {
	duplicates: number;
	result: DropShardsResult;
	shardCount: number;
	crystallizationTriggers: number[];
}

interface ObserveSoulRevealData {
	revealedCount: number;
}

type ObserveSoulToolData =
	| ObserveSoulDropData
	| ObserveSoulBatchData
	| ObserveSoulRevealData
	| {
			shard: ShardRecord;
	  };

type ObserveSoulToolResult = ToolResult<ObserveSoulToolData>;

declare function observeSoulToolHandler(
	db: SoulsDb,
	rawInput: {
		tz?: string | undefined;
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		action: 'drop' | 'drop_batch' | 'reveal' | 'retract' | 'supersede' | 'show' | 'history';
		id?: number;
		by?: number;
		reason?: string;
		content?: string | undefined;
		occurredAt?: number | string | undefined;
		idempotencyKey?: string | undefined;
		ref?: string | undefined;
		now?: number | undefined;
		source?: string | undefined;
		soulIds?: (number | string)[] | undefined;
		tags?: string[] | undefined;
		traceIds?: number[] | undefined;
		sealed?: boolean | undefined;
		shards?:
			| (Omit<DropShardInput, 'soulIds'> & {
					soulIds: (number | string)[];
			  })[]
			| undefined;
		shardIds?: number[] | undefined;
	},
): ObserveSoulToolResult;

declare const observeSoulTool: SoulsToolDefinition<
	{
		tz?: string | undefined;
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		action: 'drop' | 'drop_batch' | 'reveal' | 'retract' | 'supersede' | 'show' | 'history';
		id?: number;
		by?: number;
		reason?: string;
		content?: string | undefined;
		occurredAt?: number | string | undefined;
		idempotencyKey?: string | undefined;
		ref?: string | undefined;
		now?: number | undefined;
		source?: string | undefined;
		soulIds?: (number | string)[] | undefined;
		tags?: string[] | undefined;
		traceIds?: number[] | undefined;
		sealed?: boolean | undefined;
		shards?:
			| (Omit<DropShardInput, 'soulIds'> & {
					soulIds: (number | string)[];
			  })[]
			| undefined;
		shardIds?: number[] | undefined;
	},
	ObserveSoulToolData
>;

interface RefineSoulToolData {
	warnings?: string[] | undefined;
	trait?: TraitRecord | undefined;
	traitId?: number | undefined;
	soulId?: number | undefined;
}

type RefineSoulToolResult = ToolResult<RefineSoulToolData>;

declare function refineSoulToolHandler(
	db: SoulsDb,
	rawInput: {
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		action:
			| 'refine_with_evidence'
			| 'add_trait'
			| 'revise_trait'
			| 'revert_trait'
			| 'reactivate_trait'
			| 'cite_shard'
			| 'stamp_attuned';
		soulId?: number | string | undefined;
		traitId?: number | undefined;
		principle?: string | undefined;
		provenance?: string | undefined;
		strict?: boolean | undefined;
		operator?: string | undefined;
		reason?: string | undefined;
		shardIds?: number[] | undefined;
		traitLimit?: number | undefined;
		expectedRevision?: number | undefined;
		refineAction?: 'add' | 'revise' | undefined;
		shardId?: number | undefined;
	},
): RefineSoulToolResult;

declare const refineSoulTool: SoulsToolDefinition<
	{
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		action:
			| 'refine_with_evidence'
			| 'add_trait'
			| 'revise_trait'
			| 'revert_trait'
			| 'reactivate_trait'
			| 'cite_shard'
			| 'stamp_attuned';
		soulId?: number | string | undefined;
		traitId?: number | undefined;
		principle?: string | undefined;
		provenance?: string | undefined;
		strict?: boolean | undefined;
		operator?: string | undefined;
		reason?: string | undefined;
		shardIds?: number[] | undefined;
		traitLimit?: number | undefined;
		expectedRevision?: number | undefined;
		refineAction?: 'add' | 'revise' | undefined;
		shardId?: number | undefined;
	},
	RefineSoulToolData
>;

interface ReviewSoulsHistoryData {
	history: ReturnType<typeof getRevisionHistory>;
	reviews: Record<string, unknown>[];
}

interface ReviewSoulsListData {
	souls: SoulRecord[];
}

interface ReviewSoulsMaintenanceData {
	maintenance: MaintenanceResult;
}

interface ReviewSoulsReadinessData {
	readySouls: CrystallizationRecord[];
}

type ReviewSoulsToolData =
	| ReviewSoulsListData
	| ReviewSoulsMaintenanceData
	| ReviewSoulsReadinessData
	| ReviewSoulsHistoryData;

type ReviewSoulsToolResult = ToolResult<ReviewSoulsToolData>;

declare function reviewSoulsToolHandler(
	db: SoulsDb,
	rawInput: {
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		view: 'list' | 'maintenance' | 'readiness' | 'history';
		soulId?: number | string | undefined;
		noChange?: boolean | undefined;
		reason?: string | undefined;
	},
): ReviewSoulsToolResult;

declare const reviewSoulsTool: SoulsToolDefinition<
	{
		minSourceDiversity?: number | undefined;
		readiness?: 'converged' | 'legacy' | undefined;
		minClusterSize?: number | undefined;
		minSpreadDays?: number | undefined;
		view: 'list' | 'maintenance' | 'readiness' | 'history';
		soulId?: number | string | undefined;
		noChange?: boolean | undefined;
		reason?: string | undefined;
	},
	ReviewSoulsToolData
>;

interface ReviewTracesInput extends Omit<ListTracesOptions, 'soulId'> {
	soul?: number | string;
	withSoul?: number | string;
	view: 'list' | 'search' | 'due' | 'show' | 'history' | 'chain' | 'changed' | 'stats';
	id?: number;
	soulId?: number | string;
	withSoulId?: number | string;
	since?: TraceTime;
	within?: string | number;
	halfLifeDays?: number;
}

declare function reviewTracesToolHandler(
	db: SoulsDb,
	input: ReviewTracesInput,
): ToolResult & {
	total?: number;
	truncated?: boolean;
};

declare const reviewTracesTool: SoulsToolDefinition<ReviewTracesInput, unknown>;

interface SearchSoulsToolData {
	shards: ShardRecord[];
	count: number;
	total: number;
	hasMore: boolean;
}

type SearchSoulsToolResult = ToolResult<SearchSoulsToolData>;

declare function searchSoulsToolHandler(
	db: SoulsDb,
	rawInput: {
		query?: string | undefined;
		status?: ShardFilterStatus | undefined;
		offset?: number | undefined;
		soulId?: number | string | undefined;
		tags?: string[] | undefined;
		limit?: number | undefined;
	},
): SearchSoulsToolResult;

declare const searchSoulsTool: SoulsToolDefinition<
	{
		query?: string | undefined;
		status?: ShardFilterStatus | undefined;
		offset?: number | undefined;
		soulId?: number | string | undefined;
		tags?: string[] | undefined;
		limit?: number | undefined;
	},
	SearchSoulsToolData
>;

interface TranslateErrorOptions {
	summary?: string | undefined;
	next?: ToolNextStepHint[] | undefined;
}

declare function translateToolError(error: unknown, options?: TranslateErrorOptions): ToolFailure;

declare function soulNotFoundHints(soulId: number): ToolNextStepHint[];

declare function soulEntityHint(soulId: number, name?: string): ToolNextStepHint;

interface SoulsToolMapping {
	source: string;
	tool: string;
	action?: string | undefined;
}

declare const soulsToolMappings: readonly SoulsToolMapping[];

declare const searchSoulsToolName = 'search_souls';

declare const reviewSoulsToolName = 'review_souls';

declare const inspectSoulsItemToolName = 'inspect_souls_item';

declare const observeSoulToolName = 'observe_soul';

declare const refineSoulToolName = 'refine_soul';

declare const levelUpSoulToolName = 'level_up_soul';

declare const manageSoulToolName = 'manage_soul';

declare const traceSoulToolName = 'trace_soul';

declare const reviewTracesToolName = 'review_traces';

declare function searchSoulsNext(query?: string, soulId?: number): ToolNextStepHint;

declare function inspectSoulsItemNext(soulId: number, name?: string): ToolNextStepHint;

declare function reviewSoulsNext(message: string): ToolNextStepHint;

declare function observeSoulNext(soulId: number, message: string): ToolNextStepHint;

declare function refineSoulNext(action: string, soulId: number, message: string): ToolNextStepHint;

declare function retryNext(
	message: string,
	suggestedInput?: Record<string, unknown>,
): ToolNextStepHint;

declare function useToolNext(
	tool: string,
	message: string,
	suggestedInput?: Record<string, unknown>,
): ToolNextStepHint;

declare function toSoulRef(record: SoulRecord): ToolEntityRef;

declare function toSoulIdRef(id: number, name?: string): ToolEntityRef;

declare function toTraitRef(record: TraitRecord): ToolEntityRef;

declare function toTraitIdRef(id: number, principle?: string): ToolEntityRef;

declare function toShardRef(record: ShardRecord): ToolEntityRef;

declare function toShardIdRef(id: number): ToolEntityRef;

declare function toTraceRef(record: { id: number; text: string }): ToolEntityRef;

interface TraceSoulInput {
	action:
		| 'record_batch'
		| 'compact'
		| 'roll'
		| 'record'
		| 'revise'
		| 'settle'
		| 'link'
		| 'unlink'
		| 'tag'
		| 'untag'
		| 'cite';
	items?: (Omit<TraceSoulInput, 'action'> & {
		action?: 'record';
	})[];
	/** Physical JSONL line numbers supplied by the CLI. */
	batchLines?: number[];
	dryRun?: boolean;
	vacuum?: boolean;
	id?: number;
	traceId?: number;
	shardId?: number;
	text?: string;
	reason?: string;
	souls?: {
		soul: number | string;
		role: TraceRole | 0 | 1 | 2;
	}[];
	tags?: string[];
	dueAt?: TraceTime | null;
	createdAt?: TraceTime;
	at?: TraceTime;
	now?: TraceTime;
	tz?: string;
	weight?: number | null;
	supersedes?: number | number[] | null;
	import?: boolean;
	updatedAt?: TraceTime;
	nextDue?: TraceTime;
	as?: 'done' | 'dropped';
	settle?: RecordTraceInput['settle'];
}

declare function traceSoulToolHandler(
	db: SoulsDb,
	input: TraceSoulInput & {
		action: 'record_batch';
	},
): ToolResult<Trace[]>;

declare function traceSoulToolHandler(
	db: SoulsDb,
	input: TraceSoulInput & {
		action: 'compact';
	},
): ToolResult<ReturnType<typeof compactTraces>>;

declare function traceSoulToolHandler(db: SoulsDb, input: TraceSoulInput): ToolResult<Trace>;

declare const traceSoulTool: SoulsToolDefinition<
	TraceSoulInput,
	| Trace
	| Trace[]
	| {
			bytesBefore: number;
			bytesAfter: number;
			revisions: number;
			dryRun: boolean;
	  }
>;

declare const soulsTools: (
	| SoulsToolDefinition<
			{
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				soulId: number | string;
				history?: boolean | undefined;
				full?: boolean | undefined;
				maxMembersPerCluster?: number | undefined;
				includeEvidence?: boolean | undefined;
				includeProvenance?: boolean | undefined;
				order?: 'citations' | 'density' | undefined;
			},
			InspectSoulsItemToolData
	  >
	| SoulsToolDefinition<
			{
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				action: 'execute' | 'revert' | 'validate';
				soulId: number | string;
				strict?: boolean | undefined;
				traitLimit?: number | undefined;
				plan?: LevelUpPlan | undefined;
			},
			LevelUpSoulToolData
	  >
	| SoulsToolDefinition<ManageSoulInput, ManageSoulToolData | ManageConfigData>
	| SoulsToolDefinition<
			{
				tz?: string | undefined;
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				action: 'drop' | 'drop_batch' | 'reveal' | 'retract' | 'supersede' | 'show' | 'history';
				id?: number;
				by?: number;
				reason?: string;
				content?: string | undefined;
				occurredAt?: number | string | undefined;
				idempotencyKey?: string | undefined;
				ref?: string | undefined;
				now?: number | undefined;
				source?: string | undefined;
				soulIds?: (number | string)[] | undefined;
				tags?: string[] | undefined;
				traceIds?: number[] | undefined;
				sealed?: boolean | undefined;
				shards?:
					| (Omit<DropShardInput, 'soulIds'> & {
							soulIds: (number | string)[];
					  })[]
					| undefined;
				shardIds?: number[] | undefined;
			},
			ObserveSoulToolData
	  >
	| SoulsToolDefinition<
			{
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				action:
					| 'refine_with_evidence'
					| 'add_trait'
					| 'revise_trait'
					| 'revert_trait'
					| 'reactivate_trait'
					| 'cite_shard'
					| 'stamp_attuned';
				soulId?: number | string | undefined;
				traitId?: number | undefined;
				principle?: string | undefined;
				provenance?: string | undefined;
				strict?: boolean | undefined;
				operator?: string | undefined;
				reason?: string | undefined;
				shardIds?: number[] | undefined;
				traitLimit?: number | undefined;
				expectedRevision?: number | undefined;
				refineAction?: 'add' | 'revise' | undefined;
				shardId?: number | undefined;
			},
			RefineSoulToolData
	  >
	| SoulsToolDefinition<
			{
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				view: 'list' | 'maintenance' | 'readiness' | 'history';
				soulId?: number | string | undefined;
				noChange?: boolean | undefined;
				reason?: string | undefined;
			},
			ReviewSoulsToolData
	  >
	| SoulsToolDefinition<ReviewTracesInput, unknown>
	| SoulsToolDefinition<
			{
				query?: string | undefined;
				status?: ShardFilterStatus | undefined;
				offset?: number | undefined;
				soulId?: number | string | undefined;
				tags?: string[] | undefined;
				limit?: number | undefined;
			},
			SearchSoulsToolData
	  >
	| SoulsToolDefinition<
			TraceSoulInput,
			| Trace
			| Trace[]
			| {
					bytesBefore: number;
					bytesAfter: number;
					revisions: number;
					dryRun: boolean;
			  }
	  >
)[];

declare function getSoulsToolByName(name: string): SoulsToolDefinition<any, any> | null;

declare function listSoulsToolDefinitions(): (
	| SoulsToolDefinition<
			{
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				soulId: number | string;
				history?: boolean | undefined;
				full?: boolean | undefined;
				maxMembersPerCluster?: number | undefined;
				includeEvidence?: boolean | undefined;
				includeProvenance?: boolean | undefined;
				order?: 'citations' | 'density' | undefined;
			},
			InspectSoulsItemToolData
	  >
	| SoulsToolDefinition<
			{
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				action: 'execute' | 'revert' | 'validate';
				soulId: number | string;
				strict?: boolean | undefined;
				traitLimit?: number | undefined;
				plan?: LevelUpPlan | undefined;
			},
			LevelUpSoulToolData
	  >
	| SoulsToolDefinition<ManageSoulInput, ManageSoulToolData | ManageConfigData>
	| SoulsToolDefinition<
			{
				tz?: string | undefined;
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				action: 'drop' | 'drop_batch' | 'reveal' | 'retract' | 'supersede' | 'show' | 'history';
				id?: number;
				by?: number;
				reason?: string;
				content?: string | undefined;
				occurredAt?: number | string | undefined;
				idempotencyKey?: string | undefined;
				ref?: string | undefined;
				now?: number | undefined;
				source?: string | undefined;
				soulIds?: (number | string)[] | undefined;
				tags?: string[] | undefined;
				traceIds?: number[] | undefined;
				sealed?: boolean | undefined;
				shards?:
					| (Omit<DropShardInput, 'soulIds'> & {
							soulIds: (number | string)[];
					  })[]
					| undefined;
				shardIds?: number[] | undefined;
			},
			ObserveSoulToolData
	  >
	| SoulsToolDefinition<
			{
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				action:
					| 'refine_with_evidence'
					| 'add_trait'
					| 'revise_trait'
					| 'revert_trait'
					| 'reactivate_trait'
					| 'cite_shard'
					| 'stamp_attuned';
				soulId?: number | string | undefined;
				traitId?: number | undefined;
				principle?: string | undefined;
				provenance?: string | undefined;
				strict?: boolean | undefined;
				operator?: string | undefined;
				reason?: string | undefined;
				shardIds?: number[] | undefined;
				traitLimit?: number | undefined;
				expectedRevision?: number | undefined;
				refineAction?: 'add' | 'revise' | undefined;
				shardId?: number | undefined;
			},
			RefineSoulToolData
	  >
	| SoulsToolDefinition<
			{
				minSourceDiversity?: number | undefined;
				readiness?: 'converged' | 'legacy' | undefined;
				minClusterSize?: number | undefined;
				minSpreadDays?: number | undefined;
				view: 'list' | 'maintenance' | 'readiness' | 'history';
				soulId?: number | string | undefined;
				noChange?: boolean | undefined;
				reason?: string | undefined;
			},
			ReviewSoulsToolData
	  >
	| SoulsToolDefinition<ReviewTracesInput, unknown>
	| SoulsToolDefinition<
			{
				query?: string | undefined;
				status?: ShardFilterStatus | undefined;
				offset?: number | undefined;
				soulId?: number | string | undefined;
				tags?: string[] | undefined;
				limit?: number | undefined;
			},
			SearchSoulsToolData
	  >
	| SoulsToolDefinition<
			TraceSoulInput,
			| Trace
			| Trace[]
			| {
					bytesBefore: number;
					bytesAfter: number;
					revisions: number;
					dryRun: boolean;
			  }
	  >
)[];

declare function summarizeCount(count: number, singular: string, plural?: string): string;

declare function summarizeSoul(id: number, name: string): string;

export {
	arraySchema,
	booleanSchema,
	defineSoulsTool,
	enumSchema,
	getSoulsToolByName,
	inspectSoulsItemNext,
	inspectSoulsItemTool,
	inspectSoulsItemToolHandler,
	inspectSoulsItemToolName,
	integerArraySchema,
	integerSchema,
	levelUpSoulTool,
	levelUpSoulToolHandler,
	levelUpSoulToolName,
	listSoulsToolDefinitions,
	manageSoulTool,
	manageSoulToolHandler,
	manageSoulToolName,
	nullableStringSchema,
	numberSchema,
	objectSchema,
	observeSoulNext,
	observeSoulTool,
	observeSoulToolHandler,
	observeSoulToolName,
	oneOfSchema,
	refineSoulNext,
	refineSoulTool,
	refineSoulToolHandler,
	refineSoulToolName,
	retryNext,
	reviewSoulsNext,
	reviewSoulsTool,
	reviewSoulsToolHandler,
	reviewSoulsToolName,
	reviewTracesTool,
	reviewTracesToolHandler,
	reviewTracesToolName,
	searchSoulsNext,
	searchSoulsTool,
	searchSoulsToolHandler,
	searchSoulsToolName,
	soulEntityHint,
	soulNotFoundHints,
	soulsToolMappings,
	soulsTools,
	stringArraySchema,
	stringSchema,
	summarizeCount,
	summarizeSoul,
	toShardIdRef,
	toShardRef,
	toSoulIdRef,
	toSoulRef,
	toTraceRef,
	toTraitIdRef,
	toTraitRef,
	toolFailure,
	toolNeedsClarification,
	toolNoOp,
	toolSuccess,
	toolWarning,
	traceSoulTool,
	traceSoulToolHandler,
	traceSoulToolName,
	translateToolError,
	useToolNext,
};
export type {
	InspectSoulsItemToolData,
	InspectSoulsItemToolResult,
	JsonSchema,
	JsonSchemaType,
	LevelUpSoulToolData,
	LevelUpSoulToolResult,
	ManageSoulToolData,
	ManageSoulToolResult,
	ObserveSoulToolData,
	ObserveSoulToolResult,
	RefineSoulToolData,
	RefineSoulToolResult,
	ReviewSoulsListData,
	ReviewSoulsMaintenanceData,
	ReviewSoulsReadinessData,
	ReviewSoulsToolData,
	ReviewSoulsToolResult,
	ReviewTracesInput,
	SearchSoulsToolData,
	SearchSoulsToolResult,
	SoulsToolDefinition,
	SoulsToolMapping,
	ToolBaseResult,
	ToolClarificationCode,
	ToolDefinitionRegistry,
	ToolEntityKind,
	ToolEntityKindSet,
	ToolEntityRef,
	ToolErrorCode,
	ToolErrorKind,
	ToolFailure,
	ToolInputDescriptions,
	ToolNeedsClarification,
	ToolNextStepHint,
	ToolNextStepHintKind,
	ToolOutcomeKind,
	ToolOutputDescription,
	ToolResult,
	ToolSideEffects,
	ToolSuccess,
	ToolWarning,
	ToolWarningCode,
	TraceSoulInput,
};
