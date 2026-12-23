// Calls every library function of two builds with the same random arguments and compares
// results, thrown errors and the resulting database.
//   node test/parity/library.mjs <candidate dist> <reference dist> [seed] [calls]
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';
import { rows } from './database.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const [seed = '1', calls = '3000'] = process.argv.slice(4);
const load = (directory) => import(pathToFileURL(join(directory, 'index.js')));
const home = mkdtempSync(join(tmpdir(), 'souls-parity-'));
process.chdir(home);
const sides = await Promise.all(
	[candidate, reference].map(async (directory) => {
		const db = new DatabaseSync(':memory:');
		const api = await load(directory);
		api.initSoulsTables(db);
		return { api, db };
	}),
);

// SQLite 3.51 repeats rows after an OFFSET when an EXISTS has several matches. 0.6.3 suffers from
// that when it pages through traces; here it gets the pages that it asked for.
const old = sides[1].db;
const prepare = old.prepare.bind(old);
old.prepare = (sql) =>
	prepare(sql.includes('OFFSET') ? sql.replace(/(?<!NOT )EXISTS \(/g, '+EXISTS (') : sql);

const start = 1_760_000_000_000;
const day = 86_400_000;
let clock = start;
Date.now = () => clock;

let state = Number(seed) * 7919 + 1;
const random = () => {
	state = (state * 48271) % 2147483647;
	return state / 2147483647;
};
const below = (count) => Math.floor(random() * count);
const pick = (list) => list[below(list.length)];
const chance = (share) => random() < share;
const some = (most, make) => Array.from({ length: below(most + 1) }, make);
const maybe = (record) =>
	chance(0.3)
		? undefined
		: Object.fromEntries(
				Object.entries(record).filter(([, value]) => value !== undefined || chance(0.3)),
			);

const words =
	"reads intent before details always never not avoid Always checks the tests carefully reviews drafts late Café naïve 日本 'quoted' \"double\" 😀 \ud800 don't API: v2.1 100% a_b".split(
		' ',
	);
const sentences = [
	'Reads intent before details in every review',
	'Reads the intent before details in each review',
	'Never reads intent before details in a review',
	'Checks failing tests carefully before refactoring',
	'Checks the failing tests carefully before a refactoring',
	'Always asks a clarifying question when the goal is vague',
];
const text = () =>
	chance(0.03)
		? pick(['', '  ', '\0', 'x', '\n\t', 'a\0b'])
		: chance(0.6)
			? `${pick(sentences)}${chance(0.4) ? ` ${pick(words)}` : ''}${chance(0.1) ? '\n two  lines ' : ''}`
			: Array.from({ length: 1 + below(8) }, () => pick(words)).join(' ');
const secret = () => pick(['password: hunter22222', 'ghp_abcdefghijklmnopqrstuvwxyz0123456789']);
const name = () =>
	chance(0.05) ? pick(['', ' ']) : `${pick(['Reviewer', 'Mentor', 'Fox'])} ${below(12)}`;
const slug = () =>
	pick([undefined, undefined, `slug-${below(12)}`, null, pick(['Bad Slug', '', 'a--b', '-a'])]);
const external = () => pick([undefined, undefined, `ext-${below(9)}`, null, '']);
const tag = () =>
	pick([
		'deploy',
		'Review ',
		'ops',
		'promise',
		'belief',
		'proj:a',
		'proj:b',
		'É',
		chance(0.1) ? ' ' : 'x',
	]);
const tags = () => pick([undefined, some(3, tag)]);
const source = () =>
	pick(['session', 'delegation', 'manual_review', chance(0.1) ? ' ' : 'feedback']);
const now = () =>
	pick([undefined, undefined, clock, clock + below(90) * day, clock - below(9) * day]);
const highest = { soul: 1, trait: 1, shard: 1, trace: 1 };
const id = (kind) => (chance(0.03) ? pick([0, -1, 99999]) : 1 + below(highest[kind] + 1));
const soul = () => id('soul');
const trait = () => id('trait');
const shard = () => id('shard');
const trace = () => id('trace');
const strict = () => pick([undefined, undefined, true, false]);
const operator = () => pick([undefined, undefined, 'fox', ' ']);
const reason = () =>
	pick([undefined, 'Because it helps', chance(0.1) ? ' ' : 'done', chance(0.1) ? secret() : 'ok']);
const zone = () =>
	pick([
		undefined,
		undefined,
		'Europe/Berlin',
		'America/New_York',
		'UTC',
		chance(0.1) ? 'Bad/Zone' : 'Asia/Kolkata',
	]);
const when = () =>
	pick([
		clock - below(20) * day,
		clock + below(20) * day,
		'today',
		'tomorrow',
		'yesterday',
		`+${below(9)}d`,
		`+${below(30)}h`,
		'2025-11-10',
		'2025-10-26T02:30',
		'2025-10-26T01:30:05',
		'12.11.2025',
		'2025-11-12T10:00:00Z',
		'2025-11-12T10:00:00.123+02:00',
		pick(['2025-02-30', 'soon', '', '31.02.2025', '2025-13-01', 1.5, Number.NaN]),
	]);
const readiness = () => ({
	readiness: pick([undefined, undefined, 'legacy', 'converged', chance(0.1) ? 'bad' : 'legacy']),
	minClusterSize: pick([undefined, undefined, 1, 2, chance(0.2) ? 0 : 3]),
	minSourceDiversity: pick([undefined, undefined, 1, 2, chance(0.2) ? 1.5 : 3]),
	minSpreadDays: pick([undefined, undefined, 0, 0.5, chance(0.2) ? -1 : 2]),
	crystallizationThreshold: pick([undefined, undefined, 1, 5]),
	clusterThreshold: pick([undefined, undefined, 0.2, 0.9]),
	shardExpiryDays: pick([undefined, undefined, 1, 30, 400]),
	now: now(),
});
const evidence = () => ({
	strict: strict(),
	operator: operator(),
	reason: pick([undefined, 'wording', ' ']),
	shardIds: pick([undefined, some(3, shard)]),
	...readiness(),
});
const limit = () => pick([undefined, undefined, 1, 2, 5, 12]);
const shardInput = () => ({
	content: chance(0.03) ? secret() : text(),
	source: source(),
	soulIds: chance(0.03) ? [] : [...new Set([soul(), ...some(1, soul)])],
	...maybe({
		tags: tags(),
		sealed: pick([undefined, true, false]),
		now: pick([undefined, clock - below(30) * day]),
		occurredAt: chance(0.4) ? when() : undefined,
		idempotencyKey: chance(0.2) ? `key-${below(20)}` : undefined,
		ref: pick([undefined, 'https://x.test/1']),
		traceIds: chance(0.3) ? some(2, trace) : undefined,
		tz: zone(),
	}),
});
const page = () => ({
	status: pick([undefined, undefined, 'pending', 'sealed', 'faded', 'all', 'all']),
	soulId: pick([undefined, soul()]),
	source: pick([undefined, undefined, source()]),
	tags: pick([undefined, undefined, [tag()], [tag(), tag()]]),
	limit: pick([undefined, 0, 1, 5, 2.7, -1, 5000]),
	offset: pick([undefined, undefined, 1, 3, -2]),
	shardExpiryDays: pick([undefined, undefined, 1, 30]),
	now: now(),
});
const active = (soulId) =>
	sides[1].db
		.prepare("SELECT id FROM soul_traits WHERE soul_id=? AND status='active'")
		.all(soulId)
		.map((row) => row.id);
const plan = (soulId) => {
	const ids = active(soulId);
	const kinds = ids.map((traitId) => [traitId, below(3)]);
	const of = (kind) => kinds.filter(([, its]) => its === kind).map(([traitId]) => traitId);
	const merged = of(0);
	return {
		newEssence: text(),
		consolidations:
			merged.length || chance(0.05)
				? [{ sourceTraitIds: merged, mergedPrinciple: text(), mergedProvenance: text() }]
				: [],
		promotedTraitIds: chance(0.05) ? [trait()] : of(1),
		carriedTraitIds: chance(0.05) ? [trait(), trait()] : of(2),
	};
};
const withPlan = () => {
	const soulId = soul();
	return [soulId, plan(soulId), maybe({ strict: strict(), traitLimit: limit(), ...readiness() })];
};
const role = () => pick(['owner', 'counterpart', 'subject', 0, 1, 2, 'owner']);
const weight = () => pick([undefined, undefined, null, 0, 0.5, 1, chance(0.2) ? 1.5 : 0.8]);
const traceInput = () => ({
	text: chance(0.05) ? secret() : chance(0.1) ? `${text()} `.repeat(20) : text(),
	souls: chance(0.03)
		? []
		: [{ soulId: soul(), role: role() }, ...some(2, () => ({ soulId: soul(), role: role() }))],
	...maybe({
		tags: tags(),
		weight: weight(),
		createdAt: chance(0.3) ? when() : undefined,
		dueAt: pick([undefined, when(), null]),
		supersedes: pick([undefined, undefined, null, trace()]),
		mergedFrom: chance(0.1) ? some(2, trace) : undefined,
		reason: reason(),
		settle: chance(0.15)
			? {
					as: pick(['done', 'dropped', chance(0.1) ? 'x' : 'done']),
					reason: 'was done',
					...maybe({ at: when() }),
				}
			: undefined,
		import: pick([undefined, undefined, true]),
		updatedAt: chance(0.2) ? when() : undefined,
		now: chance(0.2) ? when() : undefined,
		tz: zone(),
	}),
});
const traceContext = () => ({
	now: chance(0.2) ? when() : undefined,
	tz: zone(),
	reason: reason(),
});
const traceQuery = () => ({
	soulId: pick([undefined, undefined, soul()]),
	role: pick([undefined, undefined, role()]),
	state: pick([undefined, undefined, 'open', 'done', 'dropped']),
	tag: pick([undefined, undefined, tag(), 'proj*']),
	tagPrefix: pick([undefined, undefined, undefined, 'proj', 'PRO']),
	tags: pick([undefined, undefined, [tag()]]),
	excludeTags: pick([undefined, undefined, [tag()]]),
	dueBefore: chance(0.2) ? when() : undefined,
	query: pick([undefined, undefined, undefined, 'INTENT', '%', 'é']),
	includeSuperseded: pick([undefined, true, false]),
	includeRetired: pick([undefined, true, false]),
	limit: pick([undefined, undefined, 1, 5, 0, chance(0.2) ? -1 : 3]),
	offset: pick([undefined, undefined, 1, 3, chance(0.1) ? 1.5 : 2]),
	all: pick([undefined, undefined, true]),
	now: chance(0.2) ? when() : undefined,
	tz: zone(),
});
const prompt = () => ({
	order: pick([undefined, 'citations', 'density']),
	includeProvenance: pick([undefined, true, false]),
	traces: pick([undefined, undefined, 'open', 'due']),
	now: now(),
});
const file = () => `file-${below(3)}.md`;
const target = () => ({
	...prompt(),
	marker: pick([undefined, undefined, 'other', chance(0.1) ? 'bad name' : 'souls']),
	budget: pick([undefined, undefined, 0, 60, 150, 400, 2000, chance(0.2) ? 1.5 : 90]),
	expectHash: pick([undefined, undefined, undefined, 'none', 'abc']),
});

const write = {
	createSoul: () => [
		{
			name: name(),
			essence: text(),
			description: text(),
			slug: slug(),
			externalId: external(),
			now: now(),
		},
	],
	updateSoul: () => [
		soul(),
		maybe({
			name: pick([undefined, name()]),
			essence: pick([undefined, text()]),
			description: pick([undefined, text()]),
			slug: slug(),
			externalId: external(),
			...evidence(),
		}) ?? {},
	],
	retireSoul: () => [chance(0.4) ? soul() : 99999, maybe({ now: now() })],
	awakenSoul: () => [soul(), maybe({ now: now(), name: pick([undefined, name()]) })],
	stampAttuned: () => [soul(), maybe({ now: now() })],
	reviewNoChange: () => [soul(), maybe({ now: now(), reason: reason() })],
	publishSoul: () => [soul(), { ...target(), into: chance(0.03) ? 'missing/file.md' : file() }],
	addTrait: () => [
		soul(),
		{ principle: text(), provenance: text(), ...evidence() },
		maybe({ traitLimit: limit() }),
	],
	reviseTrait: () => [
		trait(),
		{ principle: pick([undefined, text()]), provenance: pick([undefined, text()]), ...evidence() },
	],
	revertTrait: () => [trait(), maybe({ now: now() })],
	reactivateTrait: () => [trait(), maybe({ now: now(), strict: strict(), traitLimit: limit() })],
	refineWithEvidence: () => [
		{
			soulId: soul(),
			action: pick(['add', 'revise']),
			traitId: pick([undefined, trait()]),
			principle: text(),
			provenance: text(),
			expectedRevision: pick([undefined, undefined, undefined, 0, 3]),
			traitLimit: limit(),
			...evidence(),
			shardIds: some(3, shard),
		},
	],
	levelUp: withPlan,
	revertLevelUp: () => [soul(), maybe({ now: now() })],
	dropShard: () => [shardInput(), maybe({ ...readiness(), insertedAt: pick([undefined, clock]) })],
	dropShards: () => [some(4, shardInput), maybe(readiness())],
	citeShard: () => [shard(), trait(), maybe({ now: now() })],
	revealShards: () => [some(4, shard), maybe({ now: now() })],
	fadeExhaustedShards: () => [
		maybe({ now: now(), fadeCitationThreshold: pick([undefined, 1, 3]) }),
	],
	setSoulsConfig: () => [
		pick(['strict', 'readiness', 'x']),
		pick(['true', 'false', 'legacy', 'converged']),
	],
	initTraceTables: () => [],
	recordTrace: () => [traceInput()],
	recordTraceBatch: () => [some(3, traceInput)],
	reviseTrace: () => [
		trace(),
		{
			...maybe({
				text: pick([undefined, text(), secret()]),
				dueAt: pick([undefined, null, when()]),
				weight: weight(),
				supersedes: pick([undefined, undefined, null, trace()]),
				mergedFrom: chance(0.1) ? some(2, trace) : undefined,
				...traceContext(),
			}),
			reason: 'it moved',
		},
	],
	settleTrace: () => [
		trace(),
		{
			as: pick(['done', 'dropped']),
			at: chance(0.3) ? when() : undefined,
			...traceContext(),
			reason: 'over',
		},
	],
	rollTrace: () => [
		trace(),
		{
			nextDue: when(),
			as: pick([undefined, 'done', 'dropped']),
			at: chance(0.2) ? when() : undefined,
			text: pick([undefined, text()]),
			...traceContext(),
		},
	],
	linkTraceSoul: () => [trace(), soul(), role(), maybe(traceContext())],
	unlinkTraceSoul: () => [trace(), soul(), role(), { ...traceContext(), reason: 'wrong party' }],
	tagTrace: () => [trace(), some(3, tag), maybe(traceContext())],
	untagTrace: () => [trace(), some(3, tag), { ...traceContext(), reason: 'wrong tag' }],
	citeTrace: () => [shard(), trace(), maybe(traceContext())],
	compactTraces: () => [
		maybe({ dryRun: pick([undefined, true]), vacuum: chance(0.1) || undefined }),
	],
};
const read = {
	getSoul: () => [soul()],
	getSoulByName: () => [name()],
	getSoulByExternalId: () => [`ext-${below(9)}`],
	listSouls: () => [],
	listDormantSouls: () => [],
	getSoulProfile: () => [soul(), maybe({ ...readiness(), traitLimit: limit() })],
	renderSoul: () => [soul(), maybe(prompt())],
	renderPublication: () => [soul(), maybe({ ...target(), into: pick([undefined, file()]) })],
	diffSoul: () =>
		chance(0.5)
			? [soul(), chance(0.05) ? 'missing.md' : file(), pick([undefined, 'souls', 'other'])]
			: [
					soul(),
					'-',
					undefined,
					pick([
						'# Reviewer 1\nx\n',
						'',
						'a\nb\nc',
						'<!-- souls:begin -->\nline\n<!-- souls:end -->\n',
						'<!-- souls:end --><!-- souls:begin -->',
						sides[1].api.read.renderSoul(sides[1].db, 1).replace('intent', 'purpose'),
					]),
				],
	getSoulsConfig: () => [],
	resolveStrict: () => [strict()],
	getTrait: () => [trait()],
	listTraits: () => [
		soul(),
		maybe({
			status: pick([undefined, 'active', 'reverted', 'consolidated', 'promoted', 'odd']),
			generation: pick([undefined, undefined, 1, 2]),
		}),
	],
	countActiveTraits: () => [soul()],
	getLevelHistory: () => [soul()],
	validateLevelUpPlan: withPlan,
	getRevisionHistory: () => [
		maybe({
			soulId: pick([undefined, soul()]),
			traitId: pick([undefined, trait()]),
			limit: pick([undefined, 2, 5000]),
		}),
	],
	listShards: () => [maybe(page())],
	listShardsPage: () => [maybe(page())],
	searchShards: () => [
		pick(['intent', 'intent OR tests', '"', '', 'review*', 'NOT', text()]),
		maybe(page()),
	],
	searchShardsPage: () => [pick(['intent', 'checks tests', '日本']), maybe(page())],
	pendingShardCount: () => [soul()],
	shardCountsBySource: () => [pick([undefined, soul()])],
	shardCountsByTag: () => [pick([undefined, soul()])],
	shardCountsPerSoul: () => [],
	formatEvidence: () => [
		soul(),
		maybe({
			query: pick([undefined, undefined, 'intent']),
			tags: pick([undefined, undefined, [tag()]]),
			shardExpiryDays: pick([undefined, 5]),
			staleDays: pick([undefined, 1]),
			clusterThreshold: pick([undefined, 0.3]),
			negationWords: pick([undefined, undefined, ['Before'], []]),
			maxMembersPerCluster: pick([undefined, 0, 1, 2]),
			full: pick([undefined, true]),
			now: now(),
		}),
	],
	crystallizationReadiness: () => [maybe(readiness())],
	runMaintenance: () => [maybe({ ...readiness(), fadeCitationThreshold: pick([undefined, 1, 4]) })],
	getTrace: () => [trace()],
	listTraces: () => [maybe(traceQuery())],
	searchTraces: () => [
		{
			...maybe(traceQuery()),
			query: pick(['intent', 'rev*', '', '%', '"', 'checks tests', 'done', 'é']),
		},
	],
	dueTraces: () => [
		maybe({
			...traceQuery(),
			within: pick([undefined, '3d', '12h', '1.5d', 0, 9e8, '3', '-1d', -1]),
		}),
	],
	traceChain: () => [trace()],
	traceHistory: () => [trace()],
	traceStats: () => [
		maybe({
			...traceQuery(),
			withSoulId: pick([undefined, soul()]),
			halfLifeDays: pick([undefined, 5, 0]),
		}),
	],
	changedSince: () => [when(), maybe(traceQuery())],
	traceTablesExist: () => [],
};
const named = () =>
	chance(0.6)
		? soul()
		: pick([`slug-${below(12)}`, `ext:ext-${below(9)}`, name(), String(soul()), 'nobody']);
// Sometimes a field is missing or of a wrong type.
const damaged = (input) => {
	const names = Object.keys(input).filter((key) => input[key] !== undefined);
	const kept = Object.fromEntries(names.map((key) => [key, input[key]]));
	if (chance(0.06)) delete kept[pick(names)];
	if (chance(0.04)) kept[pick(names)] = pick([null, 7.5, 'text', [], {}, false, '']);
	return chance(0.01) ? pick([null, [], 'text', undefined]) : kept;
};
const gate = () => {
	const { readiness: kind, minClusterSize, minSourceDiversity, minSpreadDays } = readiness();
	return { readiness: kind, minClusterSize, minSourceDiversity, minSpreadDays };
};
const text2 = () => pick([undefined, text()]);
const links = () => some(2, () => ({ soul: named(), role: role() }));
const traceFields = () => {
	const { souls: _souls, supersedes, mergedFrom: _merged, ...input } = traceInput();
	return {
		...input,
		souls: [{ soul: named(), role: role() }, ...links()],
		...(supersedes === undefined ? {} : { supersedes: chance(0.3) ? some(3, trace) : supersedes }),
	};
};
const handler = {
	searchSoulsToolHandler: () => ({
		status: page().status,
		tags: page().tags,
		offset: pick([undefined, undefined, 1, 3]),
		limit: pick([undefined, 1, 5]),
		soulId: pick([undefined, named()]),
		query: pick([undefined, 'intent', 'NOT', 'checks tests', '']),
	}),
	reviewSoulsToolHandler: () => ({
		view: pick(['list', 'maintenance', 'readiness', 'history']),
		...maybe({
			...gate(),
			soulId: pick([undefined, named()]),
			noChange: pick([undefined, undefined, true, false]),
			reason: reason(),
		}),
	}),
	inspectSoulsItemToolHandler: () => ({
		soulId: named(),
		...maybe({
			...gate(),
			order: pick([undefined, 'citations', 'density']),
			full: pick([undefined, true]),
			maxMembersPerCluster: pick([undefined, 1, 0]),
			history: pick([undefined, true, false]),
			includeEvidence: pick([undefined, true, false]),
			includeProvenance: pick([undefined, true, false]),
		}),
	}),
	observeSoulToolHandler: () => {
		const action = pick([
			'drop',
			'drop',
			'drop_batch',
			'reveal',
			'retract',
			'supersede',
			'show',
			'history',
			'odd',
		]);
		const item = () => ({ ...shardInput(), soulIds: [named(), ...some(1, named)] });
		return {
			action,
			...(action === 'drop' ? item() : {}),
			...maybe({
				...gate(),
				tz: zone(),
				now: now(),
				id: shard(),
				by: pick([undefined, shard()]),
				reason: reason(),
				traceIds: chance(0.3) ? some(2, trace) : undefined,
				shards: some(3, item),
				shardIds: some(3, shard),
			}),
		};
	},
	refineSoulToolHandler: () => ({
		action: pick([
			'refine_with_evidence',
			'add_trait',
			'revise_trait',
			'revert_trait',
			'reactivate_trait',
			'cite_shard',
			'stamp_attuned',
		]),
		soulId: named(),
		traitId: pick([undefined, trait()]),
		principle: text2(),
		provenance: text2(),
		shardIds: pick([undefined, some(3, shard)]),
		shardId: pick([undefined, shard()]),
		...maybe({
			...gate(),
			strict: strict(),
			operator: operator(),
			reason: reason(),
			traitLimit: limit(),
			expectedRevision: pick([undefined, undefined, 0]),
			refineAction: pick([undefined, 'add', 'revise']),
		}),
	}),
	levelUpSoulToolHandler: () => {
		const soulId = soul();
		return {
			action: pick(['validate', 'execute', 'revert']),
			soulId,
			plan: pick([undefined, plan(soulId)]),
			...maybe({ ...gate(), traitLimit: limit(), strict: strict() }),
		};
	},
	manageSoulToolHandler: () => ({
		action: pick([
			'create',
			'update',
			'retire',
			'awaken',
			'config_set',
			'config_get',
			'config_list',
		]),
		name: pick([undefined, name()]),
		essence: text2(),
		description: text2(),
		soulId: pick([undefined, named()]),
		...maybe({
			...gate(),
			slug: slug() ?? undefined,
			externalId: external() ?? undefined,
			key: pick([undefined, 'strict', 'readiness', 'x']),
			value: pick(['true', 'false', 'legacy', 'converged']),
			strict: strict(),
			operator: operator(),
			reason: reason(),
			shardIds: some(2, shard),
		}),
	}),
	traceSoulToolHandler: () => ({
		action: pick([
			'record',
			'record',
			'revise',
			'settle',
			'link',
			'unlink',
			'tag',
			'untag',
			'cite',
			'roll',
			'record_batch',
			'compact',
		]),
		...traceFields(),
		...maybe({
			id: trace(),
			traceId: trace(),
			shardId: shard(),
			nextDue: when(),
			as: pick([undefined, 'done', 'dropped']),
			at: chance(0.2) ? when() : undefined,
			items: some(3, () => damaged(traceFields())).filter((item) => item && !Array.isArray(item)),
			batchLines: pick([undefined, [4, 9]]),
			dryRun: pick([undefined, true]),
		}),
	}),
	reviewTracesToolHandler: () => ({
		view: pick(['list', 'search', 'due', 'show', 'history', 'chain', 'changed', 'stats']),
		id: pick([undefined, trace(), trace()]),
		...maybe({
			...traceQuery(),
			since: when(),
			soulId: pick([undefined, named()]),
			soul: pick([undefined, named()]),
			withSoul: pick([undefined, named()]),
			withSoulId: pick([undefined, named()]),
			within: pick([undefined, '3d', '90d', '12h', '3']),
			halfLifeDays: pick([undefined, 5, 0]),
		}),
	}),
};
for (const [called, make] of Object.entries(handler)) handler[called] = () => [damaged(make())];
const other = { getTraitLimit: () => [maybe({ traitLimit: limit() })] };

const describe = (api, error) => ({
	error: String(error),
	name: error?.name,
	code: error?.code,
	exit: error?.exitCode,
	domain: api.isSoulsError(error),
	known: error instanceof Error,
});
// Rows straight from SQLite have no prototype; whether one has is not part of any promise.
const plain = (value) => {
	if (Array.isArray(value)) return value.map(plain);
	if (Object.getPrototypeOf(value ?? 0) === null) return { ...value };
	if (Object.getPrototypeOf(value ?? 0) !== Object.prototype) return value;
	return Object.fromEntries(Object.entries(value).map(([key, part]) => [key, plain(part)]));
};
const revive = (value) => (value === undefined ? value : structuredClone(value));
const run = ({ api, db }, group, called, args) => {
	try {
		const value =
			group === 'other' ? api.read[called](...args) : api[group][called](db, ...args.map(revive));
		if (
			called === 'reviewTracesToolHandler' &&
			value.data?.mode &&
			!args[0].query.trim() &&
			!value.data.total
		)
			value.data.mode = 'substring';
		// Whether 0.6.3 notices that a blank query has no words depends on its query plan.
		if (called === 'searchTraces' && !args[0].query.trim() && !value.total)
			value.mode = 'substring';
		return { value: plain(value), warnings: value?.warnings };
	} catch (error) {
		return describe(api, error);
	}
};

// Both sides write the same files, so each gets back what was there before it ran.
const files = () =>
	Object.fromEntries(
		readdirSync(home)
			.sort()
			.map((entry) => [entry, readFileSync(join(home, entry), 'utf8')]),
	);
const restore = (kept) => {
	for (const entry of readdirSync(home)) rmSync(join(home, entry));
	for (const [entry, content] of Object.entries(kept)) writeFileSync(join(home, entry), content);
};

let differences = 0;
let failures = 0;
const messages = new Map();
const compare = (label, [next, before]) => {
	const problem = before.error ?? before.value?.error?.message;
	if (problem) {
		failures++;
		const kind = problem.replace(/\d+/g, '#').slice(0, 70);
		messages.set(kind, (messages.get(kind) ?? 0) + 1);
	}
	if (isDeepStrictEqual(next, before) && JSON.stringify(next) === JSON.stringify(before)) return;
	if (++differences > 12) return;
	const [a, b] = [next, before].map((side) => JSON.stringify(side) ?? 'undefined');
	let at = 0;
	while (a[at] === b[at] && at < a.length) at++;
	const from = Math.max(0, at - 150);
	console.log(
		`✗ ${label.slice(0, 700)}\n  new: ${a.slice(from, at + 250)}\n  old: ${b.slice(from, at + 250)}`,
	);
};
const plans = [
	...[1, 2].flatMap(() => Object.entries(write).map((entry) => ['write', ...entry])),
	...['createSoul', 'recordTrace', 'recordTrace', 'addTrait', 'addTrait', 'dropShards'].map(
		(called) => ['write', called, write[called]],
	),
	...Array.from({ length: 12 }, () => ['write', 'dropShard', write.dropShard]),
	...Object.entries(read).map((entry) => ['read', ...entry]),
	...[1, 2, 3].flatMap(() => Object.entries(handler).map((entry) => ['tools', ...entry])),
	...Object.entries(other).map((entry) => ['other', ...entry]),
];
const tables = { soul: 'souls', trait: 'soul_traits', shard: 'soul_shards', trace: 'soul_traces' };
for (let call = 0; call < Number(calls); call++) {
	const [group, called, make] = call < 3 ? ['write', 'createSoul', write.createSoul] : pick(plans);
	const args = make();
	clock += below(day / 4);
	const kept = files();
	const results = sides.map((side) => {
		restore(kept);
		const result = run(side, group, called, args);
		return { ...result, files: files() };
	});
	compare(`${called}(${JSON.stringify(args)})`, results);
	if (group !== 'read' && call % 20 === 0)
		compare(
			`database after ${call + 1} calls, last ${called}(${JSON.stringify(args)})`,
			sides.map((side) => ({ value: rows(side.db) })),
		);
	for (const [kind, table] of Object.entries(tables))
		if (kind !== 'trace' || sides[1].api.read.traceTablesExist(sides[1].db))
			highest[kind] = sides[1].db.prepare(`SELECT max(id) AS id FROM ${table}`).get().id ?? 1;
}
compare(
	'final database',
	sides.map((side) => ({ value: rows(side.db) })),
);

const shape = (value, path = '') =>
	typeof value === 'function'
		? [`${path}()`]
		: value && typeof value === 'object'
			? Object.keys(value)
					.sort()
					.flatMap((key) => shape(value[key], `${path}.${key}`))
			: [`${path}=${JSON.stringify(value)}`];
if (!process.env.PARTIAL)
	compare(
		'exports',
		sides.map(({ api }) => ({ value: shape({ ...api }) })),
	);
rmSync(home, { recursive: true });
if (process.env.EXPLAIN)
	for (const [kind, count] of [...messages].sort((a, b) => b[1] - a[1])) console.log(count, kind);
console.log(`${calls} calls (${failures} raised), ${differences} differences`);
process.exitCode = differences ? 1 : 0;
