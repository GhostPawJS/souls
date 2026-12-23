/** The `write` namespace: changes. */
import type { SoulsDb } from './database.ts';
import type {
	AddTraitInput,
	AwakenSoulOptions,
	CreateSoulInput,
	CrystallizationCheckOptions,
	DropShardInput,
	DropShardResult,
	DropShardsResult,
	LevelUpPlan,
	LevelUpResult,
	RecordTraceInput,
	RefineWithEvidenceInput,
	RenderPublicationOptions,
	ReviseTraceInput,
	ReviseTraitInput,
	ShardRecord,
	SoulRecord,
	Trace,
	TraceOptions,
	TraceRole,
	TraceTime,
	TraitRecord,
	TraitStatus,
	UpdateSoulInput,
} from './records.ts';

declare function setSoulsConfig(db: SoulsDb, key: string, value: string): void;

declare function publishSoul(
	db: SoulsDb,
	soulId: number,
	options: RenderPublicationOptions & {
		into: string;
	},
): {
	fileHash: string;
	blockHash: string;
	text: string;
	block: string;
	trimmed: {
		traitIds: number[];
		essenceChars: number;
	};
	current: string;
	exists: boolean;
};

declare function citeShard(
	db: SoulsDb,
	shardId: number,
	traitId: number,
	options?: {
		now?: number | undefined;
	},
): ShardRecord;

declare function dropShard(
	db: SoulsDb,
	input: DropShardInput,
	options?: CrystallizationCheckOptions & {
		insertedAt?: number;
	},
): DropShardResult;

declare function dropShards(
	db: SoulsDb,
	inputs: DropShardInput[],
	options?: CrystallizationCheckOptions,
): DropShardsResult;

declare function fadeExhaustedShards(
	db: SoulsDb,
	options?: {
		fadeCitationThreshold?: number;
		now?: number;
	},
): number;

declare function revealShards(
	db: SoulsDb,
	shardIds: number[],
	options?: {
		now?: number;
	},
): ShardRecord[];

declare function awakenSoul(db: SoulsDb, id: number, options?: AwakenSoulOptions): SoulRecord;

declare function createSoul(db: SoulsDb, input: CreateSoulInput): SoulRecord;

declare function retireSoul(
	db: SoulsDb,
	id: number,
	options?: {
		now?: number;
	},
): SoulRecord;

declare function stampAttuned(
	db: SoulsDb,
	id: number,
	options?: {
		now?: number;
	},
): SoulRecord;

declare function updateSoul(db: SoulsDb, id: number, input: UpdateSoulInput): SoulRecord;

declare function addTrait(
	db: SoulsDb,
	soulId: number,
	input: AddTraitInput,
	options?: {
		traitLimit?: number;
	},
): TraitRecord;

declare function reactivateTrait(
	db: SoulsDb,
	id: number,
	options?: {
		now?: number;
		strict?: boolean;
		traitLimit?: number;
	},
): TraitRecord;

declare function revertTrait(
	db: SoulsDb,
	id: number,
	options?: {
		now?: number;
	},
): TraitRecord;

declare function reviseTrait(db: SoulsDb, id: number, input: ReviseTraitInput): TraitRecord;

declare function levelUp(
	db: SoulsDb,
	soulId: number,
	plan: LevelUpPlan,
	options?: CrystallizationCheckOptions & {
		strict?: boolean;
		traitLimit?: number;
	},
): LevelUpResult;

declare function revertLevelUp(
	db: SoulsDb,
	soulId: number,
	options?: {
		now?: number;
		onWarning?: (warning: string) => void;
	},
): void;

declare function refineWithEvidence(
	db: SoulsDb,
	input: RefineWithEvidenceInput,
): {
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
};

declare function reviewNoChange(
	db: SoulsDb,
	soulId: number,
	options?: {
		reason?: string | undefined;
		now?: number | undefined;
	},
): {
	id: number;
	soulId: number;
	reason: string | null;
	createdAt: number;
};

declare function citeTrace(
	db: SoulsDb,
	shardId: number,
	traceId: number,
	options?: TraceOptions & {
		reason?: string;
	},
): Trace & {
	shardId: number;
};

declare function compactTraces(
	db: SoulsDb,
	options?: {
		dryRun?: boolean;
		vacuum?: boolean;
	},
): {
	bytesBefore: number;
	bytesAfter: number;
	revisions: number;
	dryRun: boolean;
};

declare function initTraceTables(db: SoulsDb): void;

declare function linkTraceSoul(
	db: SoulsDb,
	id: number,
	soulId: number,
	role: TraceRole | 0 | 1 | 2,
	options?: TraceOptions & {
		reason?: string;
	},
): Trace;

declare function recordTrace(db: SoulsDb, input: RecordTraceInput): Trace;

declare function recordTraceBatch(db: SoulsDb, items: RecordTraceInput[]): Trace[];

declare function reviseTrace(db: SoulsDb, id: number, input: ReviseTraceInput): Trace;

declare function rollTrace(
	db: SoulsDb,
	id: number,
	input: TraceOptions & {
		nextDue: TraceTime;
		as?: 'done' | 'dropped';
		reason?: string;
		at?: TraceTime;
		text?: string;
	},
): Trace;

declare function settleTrace(
	db: SoulsDb,
	id: number,
	input: TraceOptions & {
		as: 'done' | 'dropped';
		reason: string;
		at?: TraceTime;
	},
): Trace;

declare function tagTrace(
	db: SoulsDb,
	id: number,
	tags: string[],
	options?: TraceOptions & {
		reason?: string;
	},
): Trace;

declare function unlinkTraceSoul(
	db: SoulsDb,
	id: number,
	soulId: number,
	role: TraceRole | 0 | 1 | 2,
	options: TraceOptions & {
		reason: string;
	},
): Trace;

declare function untagTrace(
	db: SoulsDb,
	id: number,
	tags: string[],
	options: TraceOptions & {
		reason: string;
	},
): Trace;

export {
	addTrait,
	awakenSoul,
	citeShard,
	citeTrace,
	compactTraces,
	createSoul,
	dropShard,
	dropShards,
	fadeExhaustedShards,
	initTraceTables,
	levelUp,
	linkTraceSoul,
	publishSoul,
	reactivateTrait,
	recordTrace,
	recordTraceBatch,
	refineWithEvidence,
	retireSoul,
	revealShards,
	revertLevelUp,
	revertTrait,
	reviewNoChange,
	reviseTrace,
	reviseTrait,
	rollTrace,
	setSoulsConfig,
	settleTrace,
	stampAttuned,
	tagTrace,
	unlinkTraceSoul,
	untagTrace,
	updateSoul,
};
