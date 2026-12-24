// `null` and `undefined` in every field and argument of every library function, on both builds.
// A call may fail with another error than in 0.6.3, but it must fail there and only there, and
// leave the same rows. One known difference: 0.6.3 wrote a file with the marker "null", but noted
// "souls" in its table.
// Other values can be given as JSON; `[false,0]` shows where 0.6.3 asked for truth.
//   node test/parity/nulls.mjs <candidate dist> <reference dist> [values]
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { call, isSame } from '../support/replay.ts';
import { rows } from './database.mjs';

const values = process.argv[4] ? JSON.parse(process.argv[4]) : [null, undefined];
const NOW = 1_790_000_000_000;
const DAY = 86_400_000;
Date.now = () => NOW;
const load = (dist) => import(pathToFileURL(join(resolve(dist), 'index.js')));
const sides = await Promise.all(process.argv.slice(2, 4).map(load));

const trace = (text, soulId, more) => ({
	text,
	souls: [{ soulId, role: 'owner' }],
	tags: ['promise'],
	dueAt: NOW - DAY,
	now: NOW - 5 * DAY,
	...more,
});
function make({ write, ether, initSoulsTables }) {
	const db = new DatabaseSync(':memory:');
	initSoulsTables(db);
	for (let soul = 1; soul <= 3; soul++) {
		write.createSoul(db, {
			name: `S${soul}`,
			slug: `s${soul}`,
			externalId: `x${soul}`,
			essence: `Essence ${soul}`,
			description: 'D',
			now: NOW - 40 * DAY,
		});
		for (let trait = 0; trait < 3; trait++)
			write.addTrait(db, soul, {
				principle: `Holds ${trait} of ${soul}`,
				provenance: 'p',
				now: NOW - 30 * DAY,
			});
	}
	for (let shard = 0; shard < 18; shard++)
		write.dropShard(db, {
			content: `Mira reviews tea ${shard % 3}`,
			source: ['a', 'b', 'c'][shard % 3],
			soulIds: [1 + (shard % 2)],
			tags: ['t'],
			sealed: shard === 17,
			now: NOW - (shard + 1) * DAY,
		});
	write.citeShard(db, 1, 1, { now: NOW - DAY });
	write.recordTrace(db, trace('First promise', 1));
	write.recordTrace(db, trace('Second promise', 2));
	write.recordTrace(db, trace('Third promise', 1, { supersedes: 1, weight: 0.5, tags: ['x'] }));
	write.reviseTrait(db, 1, { principle: 'Holds more', reason: 'r', now: NOW - 3 * DAY });
	write.updateSoul(db, 2, { essence: 'Other', operator: 'o', reason: 'r', now: NOW - 2 * DAY });
	write.revertTrait(db, 6, { now: NOW - DAY });
	write.retireSoul(db, 3, { now: NOW - DAY });
	ether.initEtherTables(db);
	ether.register(db, { id: 'e', kind: 'github-json', url: 'http://127.0.0.1:1/x', label: 'L' });
	db.exec(
		`INSERT INTO ether_entries (source_id, external_id, name, description, content, category, tags, metadata, fetched_at) VALUES ('e', '1', 'Tea', 'About tea', 'Brew tea', 'agent', 'a,b', NULL, 1);
INSERT INTO ether_fts(ether_fts) VALUES('rebuild')`,
	);
	return db;
}

const readiness =
	'readiness minClusterSize minSourceDiversity minSpreadDays crystallizationThreshold clusterThreshold shardExpiryDays now';
const gate = `strict shardIds operator reason ${readiness}`;
const shards = 'status offset soulId source tags limit shardExpiryDays now';
const time = 'now tz';
const traces = `tags all excludeTags tagPrefix soulId role state tag dueBefore query includeSuperseded includeRetired limit offset ${time}`;
const publication = 'traces order now includeProvenance budget marker expectHash';
const entry = { name: 'Tea', description: 'About', content: 'Brew', id: 1, sourceId: 'e' };
const record = 'import updatedAt mergedFrom settle tags weight createdAt dueAt supersedes reason';
const plan = {
	newEssence: 'Next',
	consolidations: [{ sourceTraitIds: [1, 2], mergedPrinciple: 'M', mergedProvenance: 'v' }],
	promotedTraitIds: [3],
	carriedTraitIds: [],
};

// Each function with arguments that work, and for its records the fields that they could have.
const calls = [
	['read', 'resolveStrict', [true]],
	['read', 'getLevelHistory', [1]],
	['read', 'validateLevelUpPlan', [1, plan, {}], 'strict traitLimit'],
	['read', 'runMaintenance', [{}], `fadeCitationThreshold ${readiness}`],
	['read', 'renderPublication', [1, {}], publication],
	['read', 'renderSoul', [1, {}], 'traces order now includeProvenance'],
	['read', 'diffSoul', [1, 'x.md', undefined, 'text']],
	['read', 'getRevisionHistory', [{}], 'soulId traitId limit'],
	['read', 'crystallizationReadiness', [{}], readiness],
	[
		'read',
		'formatEvidence',
		[1, {}],
		'negationWords maxMembersPerCluster full clusterThreshold tags query shardExpiryDays staleDays now',
	],
	['read', 'listShards', [{}], shards],
	['read', 'listShardsPage', [{}], shards],
	['read', 'pendingShardCount', [1]],
	['read', 'searchShards', ['tea', {}], shards],
	['read', 'searchShardsPage', ['tea', {}], shards],
	['read', 'shardCountsBySource', [1]],
	['read', 'shardCountsByTag', [1]],
	['read', 'getSoulByExternalId', ['x1']],
	['read', 'getSoul', [1]],
	['read', 'getSoulByName', ['S1']],
	['read', 'getSoulProfile', [1, {}], `traitLimit ${readiness}`],
	['read', 'changedSince', [NOW - 9 * DAY, {}], traces],
	['read', 'dueTraces', [{}], `within ${traces}`],
	['read', 'getTrace', [1]],
	['read', 'listTraces', [{}], traces],
	['read', 'searchTraces', [{ query: 'promise' }], traces],
	['read', 'traceChain', [3]],
	['read', 'traceHistory', [1]],
	['read', 'traceStats', [{}], `withSoulId halfLifeDays ${traces}`],
	['read', 'traceStats', [{ soulId: 1, withSoulId: 2 }], traces],
	['read', 'countActiveTraits', [1]],
	['read', 'getTrait', [1]],
	['other', 'getTraitLimit', [{ traitLimit: 3 }]],
	['read', 'listTraits', [1, {}], 'status generation'],
	['write', 'setSoulsConfig', ['strict', '1']],
	['write', 'citeShard', [2, 1, {}], 'now'],
	[
		'write',
		'dropShard',
		[{ content: 'New', source: 's', soulIds: [1] }, {}],
		`tz traceIds occurredAt idempotencyKey ref tags sealed now insertedAt ${readiness}`,
	],
	[
		'write',
		'dropShards',
		[[{ content: 'New', source: 's', soulIds: [1] }], {}],
		`tz traceIds occurredAt idempotencyKey ref tags sealed now ${readiness}`,
	],
	['write', 'fadeExhaustedShards', [{}], 'fadeCitationThreshold now'],
	['write', 'revealShards', [[18], {}], 'now'],
	['write', 'awakenSoul', [3, {}], 'name now'],
	['write', 'createSoul', [{ name: 'N', essence: 'E', description: 'D' }], 'externalId slug now'],
	['write', 'retireSoul', [1, {}], 'now'],
	['write', 'stampAttuned', [1, {}], 'now'],
	['write', 'updateSoul', [1, { description: 'New' }], `externalId name slug essence ${gate}`],
	['write', 'updateSoul', [1, { essence: 'New', operator: 'o', reason: 'r' }], gate],
	['write', 'addTrait', [1, { principle: 'New one', provenance: 'p' }, {}], `traitLimit ${gate}`],
	['write', 'reactivateTrait', [6, {}], 'now strict traitLimit'],
	['write', 'revertTrait', [1, {}], 'now'],
	[
		'write',
		'reviseTrait',
		[1, { principle: 'New one' }],
		'shardIds reason operator provenance now',
	],
	['write', 'levelUp', [1, plan, {}], `strict traitLimit ${readiness}`],
	['write', 'revertLevelUp', [1, {}], 'now onWarning'],
	[
		'write',
		'refineWithEvidence',
		[{ action: 'add', soulId: 1, principle: 'P new', provenance: 'q', shardIds: [2] }],
		`${gate} traitId expectedRevision traitLimit`,
	],
	[
		'write',
		'refineWithEvidence',
		[
			{
				action: 'revise',
				soulId: 1,
				traitId: 1,
				principle: 'P new',
				provenance: 'q',
				shardIds: [2],
			},
		],
		`${gate} expectedRevision traitLimit`,
	],
	['write', 'reviewNoChange', [1, {}], 'reason now'],
	['write', 'citeTrace', [2, 1, {}], `reason ${time}`],
	['write', 'compactTraces', [{}], 'dryRun vacuum'],
	['write', 'linkTraceSoul', [1, 2, 'subject', {}], `reason ${time}`],
	['write', 'recordTrace', [trace('New', 1)], `${record} ${time}`],
	[
		'write',
		'recordTrace',
		[trace('Settled', 1, { settle: { as: 'done', reason: 'r', at: NOW } })],
		record,
	],
	['write', 'recordTraceBatch', [[trace('New', 1)]], `${record} ${time}`],
	[
		'write',
		'reviseTrace',
		[2, { text: 'New', reason: 'r' }],
		`mergedFrom dueAt weight supersedes ${time}`,
	],
	['write', 'reviseTrace', [3, { reason: 'r' }], `text mergedFrom dueAt weight supersedes ${time}`],
	['write', 'rollTrace', [2, { nextDue: NOW + DAY }], `as reason at text ${time}`],
	['write', 'settleTrace', [2, { as: 'done', reason: 'r' }], `at ${time}`],
	['write', 'tagTrace', [1, ['new'], {}], `reason ${time}`],
	['write', 'unlinkTraceSoul', [1, 1, 'owner', { reason: 'r' }], time],
	['write', 'untagTrace', [1, ['promise'], { reason: 'r' }], time],
	['write', 'publishSoul', [1, { into: 'new.md' }], publication],
	['write', 'publishSoul', [1, { into: 'marked.md' }], publication],
	['read', 'renderPublication', [1, { into: 'marked.md' }], publication],
	['read', 'diffSoul', [1, 'marked.md', 'souls']],
	['read', 'diffSoul', [1, 'plain.md']],
	...[
		['searchSoulsToolHandler', { query: 'tea', soulId: 1 }, 'status tags offset limit'],
		['searchSoulsToolHandler', {}, 'query soulId status tags'],
		...['list', 'maintenance', 'readiness', 'history'].map((view) => [
			'reviewSoulsToolHandler',
			{ view, soulId: 1 },
			`noChange reason ${readiness}`,
		]),
		[
			'inspectSoulsItemToolHandler',
			{ soulId: 1, includeEvidence: true },
			`order full maxMembersPerCluster history includeProvenance ${readiness}`,
		],
		[
			'observeSoulToolHandler',
			{ action: 'drop', content: 'New', source: 's', soulIds: [1] },
			`tz traceIds occurredAt idempotencyKey ref tags sealed now ${readiness}`,
		],
		[
			'observeSoulToolHandler',
			{ action: 'drop_batch', shards: [{ content: 'New', source: 's', soulIds: [1] }] },
			'tz traceIds',
		],
		['observeSoulToolHandler', { action: 'reveal', shardIds: [18] }, ''],
		['observeSoulToolHandler', { action: 'retract', id: 2, reason: 'r' }, ''],
		['observeSoulToolHandler', { action: 'supersede', id: 2, by: 3 }, 'reason'],
		['observeSoulToolHandler', { action: 'show', id: 2 }, ''],
		['observeSoulToolHandler', { action: 'history', id: 2 }, ''],
		[
			'refineSoulToolHandler',
			{
				action: 'refine_with_evidence',
				soulId: 1,
				traitId: 1,
				refineAction: 'revise',
				principle: 'P new',
				provenance: 'q',
				shardIds: [2],
			},
			`${gate} expectedRevision traitLimit`,
		],
		[
			'refineSoulToolHandler',
			{ action: 'add_trait', soulId: 1, principle: 'P new', provenance: 'q' },
			`${gate} traitLimit`,
		],
		[
			'refineSoulToolHandler',
			{ action: 'revise_trait', traitId: 1, principle: 'P new', provenance: 'q' },
			'operator reason shardIds',
		],
		['refineSoulToolHandler', { action: 'revert_trait', traitId: 1 }, ''],
		['refineSoulToolHandler', { action: 'reactivate_trait', traitId: 6 }, 'strict traitLimit'],
		['refineSoulToolHandler', { action: 'cite_shard', traitId: 1, shardId: 2 }, ''],
		['refineSoulToolHandler', { action: 'stamp_attuned', soulId: 1 }, ''],
		...['validate', 'execute', 'revert'].map((action) => [
			'levelUpSoulToolHandler',
			{ action, soulId: 1, plan },
			`strict traitLimit ${readiness}`,
		]),
		[
			'manageSoulToolHandler',
			{ action: 'create', name: 'N', essence: 'E', description: 'D' },
			'slug externalId',
		],
		[
			'manageSoulToolHandler',
			{ action: 'update', soulId: 1, name: 'N', essence: 'E', description: 'D' },
			`slug externalId ${gate}`,
		],
		['manageSoulToolHandler', { action: 'update', soulId: 1, name: 'N' }, 'essence description'],
		['manageSoulToolHandler', { action: 'retire', soulId: 1 }, ''],
		['manageSoulToolHandler', { action: 'awaken', soulId: 3 }, 'name'],
		['manageSoulToolHandler', { action: 'config_set', key: 'strict', value: 'true' }, ''],
		['manageSoulToolHandler', { action: 'config_get', key: 'strict' }, ''],
		[
			'traceSoulToolHandler',
			{ action: 'record', text: 'New', souls: [{ soul: 1, role: 'owner' }] },
			`${record} ${time}`,
		],
		[
			'traceSoulToolHandler',
			{ action: 'record_batch', items: [{ text: 'New', souls: [{ soul: 1, role: 'owner' }] }] },
			`import batchLines ${time}`,
		],
		[
			'traceSoulToolHandler',
			{ action: 'revise', id: 3, text: 'New', reason: 'r' },
			`dueAt weight supersedes mergedFrom ${time}`,
		],
		['traceSoulToolHandler', { action: 'settle', id: 2, as: 'done', reason: 'r' }, `at ${time}`],
		[
			'traceSoulToolHandler',
			{ action: 'link', id: 1, souls: [{ soul: 2, role: 'subject' }] },
			`reason ${time}`,
		],
		[
			'traceSoulToolHandler',
			{ action: 'unlink', id: 1, souls: [{ soul: 1, role: 'owner' }], reason: 'r' },
			time,
		],
		['traceSoulToolHandler', { action: 'tag', id: 1, tags: ['new'] }, `reason ${time}`],
		['traceSoulToolHandler', { action: 'untag', id: 1, tags: ['promise'], reason: 'r' }, time],
		['traceSoulToolHandler', { action: 'cite', id: 1, shardId: 2 }, `reason ${time}`],
		[
			'traceSoulToolHandler',
			{ action: 'roll', id: 2, nextDue: NOW + DAY },
			`as at text reason ${time}`,
		],
		['traceSoulToolHandler', { action: 'compact' }, 'dryRun vacuum'],
		...['list', 'search', 'due', 'show', 'history', 'chain', 'changed', 'stats'].map((view) => [
			'reviewTracesToolHandler',
			{ view, id: 1, query: 'promise', since: NOW - 9 * DAY },
			`${traces} soul withSoul withSoulId within halfLifeDays`,
		]),
	].map(([name, input, fields]) => ['tools', name, [input], fields]),
	['ether', 'countEntries', ['e']],
	['ether', 'getEntry', [1]],
	['ether', 'getSource', ['e']],
	['ether', 'manifest', [entry, {}], 'name description slug now'],
	['ether', 'register', [{ id: 'f', kind: 'github-csv', url: 'u', label: 'L' }]],
	['ether', 'removeSource', ['e']],
	['ether', 'search', ['tea', {}], 'sourceId category limit'],
];

/** The arguments with `odd` in one place each: a whole argument, or any field at any depth. */
function* variants(value, odd, fields, path = '') {
	yield [path, odd];
	if (Array.isArray(value))
		for (const [index, part] of value.entries())
			for (const [at, changed] of variants(part, odd, fields, `${path}[${index}]`))
				yield [at, value.with(index, changed)];
	else if (typeof value === 'object' && value)
		for (const name of new Set([...Object.keys(value), ...fields]))
			for (const [at, changed] of variants(value[name], odd, [], `${path}.${name}`))
				yield [at, { ...value, [name]: changed }];
}

const home = mkdtempSync(join(tmpdir(), 'souls-nulls-'));
process.chdir(home);
const files = () => readdirSync(home).map((name) => [name, readFileSync(join(home, name), 'utf8')]);
const clean = () => {
	for (const name of readdirSync(home)) rmSync(join(home, name));
	writeFileSync('plain.md', 'Text\n');
	writeFileSync('marked.md', 'Text\n<!-- souls:begin -->\nOld\n<!-- souls:end -->\n');
};

let count = 0;
const found = new Map();
for (const [group, name, args, fields = ''] of calls)
	for (const odd of values)
		for (const [index, arg] of args.entries())
			for (const [path, changed] of variants(arg, odd, fields.split(' ').filter(Boolean))) {
				count++;
				const given = args.with(index, changed);
				const [a, b] = sides.map((api) => {
					clean();
					const db = make(api);
					const needsDb = group === 'ether';
					const answer = needsDb
						? call(
								{ ...api, read: { it: () => api.ether[name](db, ...given) } },
								db,
								'read',
								'it',
								[],
							)
						: call(api, db, group, name, given);
					const state = { ...rows(db), files: files() };
					db.close();
					return { answer, state };
				});
				const fails = [a, b].map(({ answer }) => 'error' in answer || answer.value?.ok === false);
				const same = fails[0] && fails[1] ? true : isSame(a.answer, b.answer);
				if (same && isSame(a.state, b.state)) continue;
				if (name === 'publishSoul' && path === '.marker' && isSame(a.answer, b.answer)) continue;
				const show = ({ answer }) =>
					(answer.error ?? JSON.stringify(answer.value) ?? 'undefined').slice(0, 150);
				found.set(
					`${name}(${index}${path}: ${odd})`,
					`\n   new ${show(a)}\n   old ${show(b)}${isSame(a.state, b.state) ? '' : '\n   rows differ'}`,
				);
			}
for (const [where, what] of found) console.log(where, what);
console.log(`${count} calls, ${found.size} differ`);
rmSync(home, { recursive: true });
process.exitCode = found.size ? 1 : 0;
