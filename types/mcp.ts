/** @ghostpaw/souls/mcp: the MCP server, and the parts to build another. */
import type { Readable, Writable } from 'node:stream';
import type { SoulsDb } from './database.ts';

declare function serveSoulsMcp(options?: { db?: SoulsDb; dbPath?: string }): Promise<void>;

declare const soulsMcpInstructions =
	'Use trace_soul for persistent dated facts and commitments; use review_traces for list, search (query required; ranked text with substring fallback), due, show, history, chain, changed and stats. Settle as done or dropped with a reason. Roll settles and creates the next open trace atomically with nextDue. Use record_batch items for atomic imports, import to preserve historical updatedAt, and compact only for explicit revision text maintenance. Supersedes accepts a primary id or an array including merge parents; each parent has one successor. Filter commitments with excludeTags: ["belief"], use tagPrefix for categories, and page reads with limit and offset or all. Use observe_soul retract with id and reason, supersede with id and by, or show/history to inspect retained withdrawal metadata. Withdrawn shards do not contribute readiness or citations. Local ISO datetimes resolve using tz, TZ, then the host zone. Calendar dates resolve to local midnight using tz, TZ, then the system zone; a bare due date means the end of that local day. Stats preserve legacy all-dated promiseSettleRate and add promiseSettleRateTagged; chain heads and weights default to 20 with headsTotal/headsTruncated and weightsTotal/weightsTruncated. Shards may cite traceIds. Default readiness requires one converged cluster of at least three shards spanning two sources; readiness legacy restores the prior gate. render --traces open|due opts into commitments. Souls stores cognitive identities, traits, and behavioral evidence locally. Search and inspect evidence before proposing changes. Record observations with provenance, refine traits with supporting evidence, and validate level-up plans before execution. Retirement makes a soul dormant; reversion restores earlier state. Ask for clarification when the intended action is ambiguous. Hosts can publish with render <soul> --into <file> --expect-hash <sha256|none>; --budget bounds the entire file and trims only the marker block. diff <soul> --against <file> exits 0 when equal and 1 when different. Soul references resolve numeric id, ext:<externalId>, slug, then name; bare UUIDs fall back to external IDs. CLI -q, --quiet suppresses stdout; array flags can be repeated or accept JSON arrays (commas stay literal). shard add --batch @file imports JSON arrays or JSON Lines. render accepts --order citations|density (default citations), --provenance and --no-provenance (stored souls omit provenance by default). Profiles expose freshness, headroom and evidenceRatio; health is their clamped product. Readiness options minSourceDiversity and minSpreadDays default to 2 and 1; CLI flags are --min-source-diversity and --min-spread-days. level validate without --plan reports readiness and blockers; with --plan it validates the plan. soul update --shard-ids may be repeated to cite essence evidence. Non-strict essence updates with both operator and reason suppress evidence warnings. Use review <soul> --no-change --reason <text> to record a review without edits. Persistent strict checks: config set strict true|false; per-call strict or --no-strict overrides GHOSTPAW_SOULS_STRICT (1/true/yes or 0/false/no), then the database setting. Shards accept occurredAt, idempotencyKey, and ref; a one-day spread must span two sources by occurrence time. Named operator corrections bypass readiness and remain in revision history. Capacity-sensitive refinement and level commands accept --trait-limit. report --expect-ids @file or @- checks external bindings (exit 0 matching, 1 different).';

interface JsonSchema {
	type?: string | readonly string[] | undefined;
	description?: string | undefined;
	properties?: Record<string, JsonSchema> | undefined;
	required?: readonly string[] | undefined;
	enum?: readonly unknown[] | undefined;
	items?: JsonSchema | undefined;
	oneOf?: readonly JsonSchema[] | undefined;
}
interface SurfaceTool<TCtx> {
	name: string;
	cli?: {
		noun?: string;
		verb: string;
		positionals?: string[];
		/** Input properties whose CLI value may be `@path`, `@-` or `@@text`; every other value is literal. */
		fileArgs?: readonly string[];
		/** Optional compatibility schema used only when rendering command help. */
		helpInputSchema?: JsonSchema;
		action?: {
			property: string;
			verbs?: Record<string, string>;
			positionals?: Record<string, string[]>;
		};
	};
	title?: string;
	description: string;
	inputSchema: JsonSchema & {
		type: 'object';
	};
	whenToUse?: string;
	whenNotToUse?: string;
	readOnly?: boolean;
	sideEffects?: string;
	handler(ctx: TCtx, input: Record<string, unknown>): unknown | Promise<unknown>;
}
interface ToolAnnotations {
	readOnlyHint: boolean;
	destructiveHint: boolean;
	idempotentHint: boolean;
	openWorldHint: boolean;
}
interface JsonRpcRequest {
	jsonrpc: '2.0';
	id?: string | number | null;
	method: string;
	params?: Record<string, unknown>;
}
interface JsonRpcError {
	code: number;
	message: string;
	data?: unknown;
}
type JsonRpcResponse = {
	jsonrpc: '2.0';
	id: string | number | null;
} & (
	| {
			result: object;
	  }
	| {
			error: JsonRpcError;
	  }
);
interface McpServer {
	handleMessage(msg: unknown): Promise<object | undefined>;
	handleLine(line: string): Promise<string | undefined>;
}
declare function isErrorResult(result: unknown): boolean;

declare const MCP_LATEST_PROTOCOL_VERSION = '2026-07-28';
declare const MCP_SUPPORTED_PROTOCOL_VERSIONS: readonly [
	'2026-07-28',
	'2025-11-25',
	'2025-06-18',
	'2025-03-26',
	'2024-11-05',
];
interface McpServerOptions<TCtx> {
	name: string;
	version: string;
	title?: string;
	description?: string;
	instructions?: string;
	tools: readonly SurfaceTool<TCtx>[];
	context: () => TCtx | Promise<TCtx>;
	annotations?: (tool: SurfaceTool<TCtx>) => ToolAnnotations;
	isErrorResult?: (result: unknown) => boolean;
}
declare function createMcpServer<TCtx>(options: McpServerOptions<TCtx>): McpServer;

declare function serveMcpStdio(
	server: McpServer,
	options?: {
		input?: Readable;
		output?: Writable;
	},
): Promise<void>;

declare function createSoulsMcpServer(options?: { db?: SoulsDb; dbPath?: string }): McpServer;

export {
	type JsonRpcError,
	type JsonRpcRequest,
	type JsonRpcResponse,
	type JsonSchema,
	MCP_LATEST_PROTOCOL_VERSION,
	MCP_SUPPORTED_PROTOCOL_VERSIONS,
	type McpServer,
	type McpServerOptions,
	type SurfaceTool,
	type ToolAnnotations,
	createMcpServer,
	createSoulsMcpServer,
	isErrorResult,
	serveMcpStdio,
	serveSoulsMcp,
	soulsMcpInstructions,
};
