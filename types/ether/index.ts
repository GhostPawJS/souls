/** The `ether` namespace: a catalogue of prompts from public collections. */
import type { SoulsDb } from '../database.ts';
import { SoulsError } from '../errors.ts';
import type { SoulRecord } from '../records.ts';

declare function countEntries(db: SoulsDb, sourceId?: string): number;

declare class EtherError extends SoulsError {
	name: string;
}

declare class EtherFetchError extends EtherError {
	name: string;
}

declare class EtherParseError extends EtherError {
	name: string;
}

declare class EtherNotFoundError extends EtherError {
	name: string;
}

declare function isEtherError(value: unknown): value is EtherError;

type EtherSourceKind = 'github-csv' | 'github-json';

interface EtherSourceInput {
	id: string;
	kind: EtherSourceKind;
	url: string;
	label: string;
}

interface EtherSourceRow {
	id: string;
	kind: string;
	url: string;
	label: string;
	etag: string | null;
	last_fetched_at: number | null;
	entry_count: number;
}

interface EtherSource {
	id: string;
	kind: EtherSourceKind;
	url: string;
	label: string;
	etag: string | null;
	lastFetchedAt: number | null;
	entryCount: number;
}

interface RawEtherEntry {
	externalId: string;
	name: string;
	description: string;
	content: string;
	category?: string | undefined;
	tags?: string | undefined;
	metadata?: string | undefined;
}

interface EtherEntryRow {
	id: number;
	source_id: string;
	external_id: string;
	name: string;
	description: string;
	content: string;
	category: string | null;
	tags: string | null;
	metadata: string | null;
	fetched_at: number;
}

interface EtherEntry {
	id: number;
	sourceId: string;
	externalId: string;
	name: string;
	description: string;
	content: string;
	category: string | null;
	tags: string[];
	metadata: Record<string, unknown> | null;
	fetchedAt: number;
}

interface EtherSearchResult {
	id: number;
	sourceId: string;
	name: string;
	description: string;
	content: string;
	category: string | null;
	tags: string[];
	rank: number;
}

interface EtherRefreshResult {
	sourceId: string;
	entriesWritten: number;
	skipped: boolean;
	durationMs: number;
}

interface EtherRefreshAllResult {
	results: EtherRefreshResult[];
	totalEntries: number;
}

interface FetchTextResult {
	body: string;
	etag: string | null;
	status: number;
}

interface SearchOptions {
	sourceId?: string | undefined;
	category?: string | undefined;
	limit?: number | undefined;
}

interface ManifestOptions {
	name?: string | undefined;
	description?: string | undefined;
	slug?: string | undefined;
	now?: number | undefined;
}

interface RefreshOptions {
	timeoutMs?: number | undefined;
}

declare function fetchText(
	url: string,
	options?: {
		etag?: string | null;
		timeoutMs?: number;
	},
): Promise<FetchTextResult>;

declare function getEntry(db: SoulsDb, entryId: number): EtherEntry | undefined;

declare function mapEntryRow(row: EtherEntryRow): EtherEntry;

declare function initEtherTables(db: SoulsDb): void;

declare const AWESOME_PROMPTS: EtherSourceInput;

declare const ROSEHILL_LIBRARY: EtherSourceInput;

declare const ALL_KNOWN_SOURCES: readonly EtherSourceInput[];

declare function listSources(db: SoulsDb): EtherSource[];

declare function getSource(db: SoulsDb, sourceId: string): EtherSource | undefined;

declare function manifestSoul(
	soulsDb: SoulsDb,
	entry: EtherEntry,
	options?: ManifestOptions,
): SoulRecord;

declare function parseCsvSource(text: string): RawEtherEntry[];

declare function parseJsonSource(text: string): RawEtherEntry[];

declare function refreshAll(db: SoulsDb, options?: RefreshOptions): Promise<EtherRefreshAllResult>;

declare function refreshSource(
	db: SoulsDb,
	sourceId: string,
	options?: RefreshOptions,
): Promise<EtherRefreshResult>;

declare function registerDefaults(db: SoulsDb): void;

declare function registerSource(db: SoulsDb, source: EtherSourceInput): void;

declare function removeSource(db: SoulsDb, sourceId: string): void;

declare function searchEther(
	db: SoulsDb,
	query: string,
	options?: SearchOptions,
): EtherSearchResult[];

export {
	ALL_KNOWN_SOURCES,
	AWESOME_PROMPTS,
	EtherError,
	EtherFetchError,
	EtherNotFoundError,
	EtherParseError,
	ROSEHILL_LIBRARY,
	countEntries,
	fetchText,
	getEntry,
	getSource,
	initEtherTables,
	isEtherError,
	listSources,
	manifestSoul as manifest,
	mapEntryRow,
	parseCsvSource,
	parseJsonSource,
	refreshAll,
	refreshSource,
	registerSource as register,
	registerDefaults,
	removeSource,
	searchEther as search,
};
export type {
	EtherEntry,
	EtherEntryRow,
	EtherRefreshAllResult,
	EtherRefreshResult,
	EtherSearchResult,
	EtherSource,
	EtherSourceInput,
	EtherSourceKind,
	EtherSourceRow,
	FetchTextResult,
	ManifestOptions,
	RawEtherEntry,
	RefreshOptions,
	SearchOptions,
};
