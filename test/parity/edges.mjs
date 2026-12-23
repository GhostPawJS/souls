// Calls that random arguments hardly ever make: every form of a moment, limits and wrong input.
const now = 1_760_000_000_000;
const day = 86_400_000;
const soul = [{ soulId: 1, role: 'owner' }];
const trace = (fields) => ['write', 'recordTrace', [{ text: 'Call Mira', souls: soul, ...fields }]];
const tool = (name, input) => ['tools', `${name}ToolHandler`, [input]];
const helper = (name, ...args) => ['helpers', name, args];
const ether = (name, ...args) => ['ether', name, args];

const moments = [
	...['now', ' today ', 'today', 'tomorrow', 'yesterday', '+0d', '-3d', '+3D', '+d', '3d', '+1.5d'],
	...[
		'+99999999d',
		'-3000000d',
		'+4000000d',
		'+999999999999h',
		'-12h',
		'+h',
		String(now),
		'-5',
		'7',
	],
	...[
		'2025-11-12T10:00',
		'2025-11-12T10:00:07',
		'2025-11-12T10:00:07.5',
		'2025-11-12T10:00:07.1234',
	],
	...[
		'2025-11-12T10:00:07.123456Z',
		'2025-11-12T10:00:07.12345+02:00',
		'2025-11-12T10:00:07.x234Z',
	],
	...[
		'2025-11-12T10:00:',
		'2025-11-12T10:00:7',
		'2025-11-12T10:00:07.',
		'2025-11-12T10',
		'2025-11-12T',
	],
	...['2025-11-12T24:00', '2025-11-12T24:00Z', '2025-11-12T24:00:01Z', '2025-11-12T25:00Z'],
	...[
		'2025-11-12T10:60Z',
		'2025-11-12T10:00:60Z',
		'2025-11-12T10:00-07:30',
		'2025-11-12T10:00+24:00',
	],
	...[
		'2025-11-12T10:00+02:60',
		'2025-11-12T10:00+0200',
		'2025-11-12 10:00',
		'2025-11-12 10:00:07Z',
	],
	...[
		'2025-11-12 10:00+01:00',
		'2025-11-12  10:00',
		'2025-11-12T10:00z',
		'2025-02-29',
		'2024-02-29',
	],
	...[
		'29.02.2024',
		'30.02.2024',
		'1.2.2024',
		'00.01.2024',
		'2025-00-10',
		'2025-1-10',
		'0000-01-01',
	],
	...['0099-05-05T10:00', '9999-12-31', '9999-12-31T23:59', '1890-01-01T00:00', '2025-03-30T02:30'],
	...['2025-10-26T02:30', 'NOW', 'Z', '+02:00', '10:00Z', '٣d', '2025-11-12T10:00:07.5+02:00'],
	...[now, now + 0.5, 999_999_999_999, 1e12, 8.64e15, 8.64e15 + 1, 1e300, -now, 0],
];

export const edges = [
	...['Reviewer', 'Mentor', 'Twin', 'Twin'].map((name, at) => [
		'write',
		'createSoul',
		[{ name, essence: 'Reads intent.', description: 'D', ...(at === 1 ? { slug: 'mentor' } : {}) }],
	]),
	...moments.map((dueAt) => trace({ dueAt, tz: 'Europe/Berlin' })),
	...moments
		.slice(0, 40)
		.map((at) => ['read', 'changedSince', [at, { tz: 'America/St_Johns', limit: 1 }]]),
	...['today', '2025-11-12T10:00', 'now', 7].flatMap((at) => [
		trace({ createdAt: at, updatedAt: at, now, tz: 'Pacific/Apia' }),
		trace({ dueAt: at, now: '2025-06-01', tz: '+02:00' }),
		trace({ dueAt: at, now: at }),
		trace({ dueAt: at, tz: 'Mars/Olympus' }),
	]),
	...['now', 'today', '-3d', 'x', 5e11].map((occurredAt) => [
		'write',
		'dropShard',
		[
			{
				content: `Seen ${occurredAt}`,
				source: 'chat',
				soulIds: [1],
				occurredAt,
				tz: 'Asia/Kathmandu',
			},
		],
	]),

	// Words that turn a rule around, at the start, at the end and inside of others.
	...[
		"Don't read diffs before tests",
		"Read diffs before tests, or don't",
		"undon't read diffs before tests",
	]
		.concat('Avoid diffs before tests', 'Dont read diffs before tests', 'Read diffs without tests')
		.map((principle) => ['write', 'addTrait', [1, { principle, provenance: 'seen' }]]),
	['read', 'formatEvidence', [1]],
	['read', 'formatEvidence', [1, { negationWords: ['read'], query: '' }]],
	['read', 'formatEvidence', [99999]],
	['write', 'addTrait', [1, { principle: 'One more', provenance: 'seen' }, { traitLimit: 6 }]],
	[
		'write',
		'dropShards',
		[
			[1, 2, 3].map((n) => ({
				content: `Reads diffs ${n} before tests`,
				source: `s${n}`,
				soulIds: [1, 2, 3],
			})),
		],
	],
	['read', 'formatEvidence', [1, { query: 'diffs' }]],
	['read', 'formatEvidence', [1, { traitLimit: 3, redundancyThreshold: 0.1 }]],

	// Publications.
	...['a_b', '', '-a', 'a-b', '9', 'A'].map((marker) => [
		'read',
		'renderPublication',
		[1, { marker }],
	]),
	...[0, 1, 80, 200].map((budget) => [
		'read',
		'renderPublication',
		[1, { budget, traces: 'open' }],
	]),
	['write', 'publishSoul', [1, { into: 'edge.md' }]],
	['read', 'diffSoul', [1, 'edge.md']],
	['write', 'publishSoul', [1, { into: 'edge.md', marker: 'second' }]],
	['write', 'publishSoul', [1, { into: 'edge.md', expectHash: 'none' }]],
	['read', 'renderPublication', [1, { into: '' }]],
	...['<!-- souls:begin -->', '<!-- souls:begin --><!-- souls:end --><!-- souls:end -->']
		.concat(
			'<!-- souls:begin -->\n\na\n\n<!-- souls:end -->',
			'<!-- souls:begin -->a<!-- souls:end -->',
		)
		.map((content) => ['read', 'diffSoul', [1, '-', 'souls', content]]),

	// Traces: what does not fit together.
	trace({ settle: { as: 'open', reason: 'no' } }),
	trace({ reason: 'top', settle: { as: 'done' } }),
	...[5, null, true, {}, ['a']].flatMap((odd) => [
		trace({ text: odd }),
		trace({ reason: odd }),
		trace({ settle: { as: 'done', reason: odd } }),
		['write', 'reviseTrace', [1, { text: odd, reason: 'r' }]],
		['write', 'reviseTrace', [1, { text: 'New', reason: odd }]],
		['write', 'untagTrace', [1, ['a'], { reason: odd }]],
		['write', 'tagTrace', [1, ['a'], { reason: odd }]],
		['write', 'rollTrace', [1, { nextDue: now, reason: odd }]],
		['write', 'rollTrace', [1, { nextDue: now, text: odd }]],
	]),
	trace({ reason: 'top', settle: { as: 'done', reason: 'own' } }),
	// 32 bits are not enough to tell souls and pages apart.
	...['4294967297', '2147483649', '99999999999999999999'].flatMap((soulId) => [
		tool('manageSoul', { action: 'retire', soulId }),
		tool('inspectSoulsItem', { soulId }),
	]),
	tool('reviewTraces', { view: 'list', offset: 3000000000 }),
	['read', 'listTracesPage', [{ offset: 4294967296, limit: 1 }]],
	...[[2], 2].map((mergedFrom) =>
		tool('traceSoul', {
			action: 'record',
			text: 'Merged',
			souls: [{ soul: 1, role: 'owner' }],
			mergedFrom,
		}),
	),
	// Rolling supersedes the rolled trace, whatever else is asked for.
	...[[2, 3], [1], [], 2, null, [0, 'x']].flatMap((supersedes, at) => {
		const text = `Rolled ${at}`;
		const kept = ['write', 'recordTrace', [{ text, souls: soul }]];
		const roll = { action: 'roll', id: 4 + at, nextDue: now, text, supersedes };
		return [kept, tool('traceSoul', roll), tool('traceSoul', { ...roll, id: 2 })];
	}),
	trace({ settle: { as: 'done', at: now + 400 * day } }),
	trace({ mergedFrom: [1, 1] }),
	trace({ supersedes: 1, mergedFrom: [1] }),
	trace({ mergedFrom: [1, 2], reason: 'both' }),
	trace({ supersedes: 1 }),
	trace({ souls: [{ soulId: 1, role: 'judge' }] }),
	trace({ souls: [{ soulId: 1, role: 3 }] }),
	trace({ weight: -0.1 }),
	[
		'write',
		'recordTraceBatch',
		[
			[
				{ text: 'Fine', souls: soul },
				{ text: '', souls: soul },
			],
		],
	],
	['write', 'reviseTrace', [2, { text: 'Without a reason' }]],
	['write', 'reviseTrace', [2, { reason: 'nothing changes' }]],
	['write', 'settleTrace', [2, { as: 'open', reason: 'x' }]],
	['write', 'settleTrace', [2, { as: 'done', reason: 'x' }]],
	['write', 'settleTrace', [2, { as: 'done', reason: 'x' }]],
	['write', 'rollTrace', [2, { nextDue: 'tomorrow', reason: 'x' }]],
	// What is left out differs from what is null, and not in the same way everywhere.
	trace({ createdAt: null }),
	trace({ updatedAt: null }),
	trace({ updatedAt: null, import: true }),
	trace({ settle: { as: 'done', reason: 'x', at: null } }),
	['write', 'settleTrace', [3, { as: 'done', reason: 'x', at: null }]],
	...[{ at: null }, { nextDue: null }, {}].map((fields) => ['write', 'rollTrace', [4, fields]]),
	['write', 'compactTraces', [{ vacuum: true }]],
	['write', 'compactTraces', []],
	...[
		undefined,
		{},
		{ all: true, limit: 1 },
		{ limit: 0 },
		{ limit: 1e9 },
		{ offset: 3 },
		{ tag: '*' },
	]
		.concat(
			{ tag: 'a_b*' },
			{ tags: [] },
			{ excludeTags: ['x', 'y'] },
			{ state: 'late' },
			{ role: 9 },
		)
		.flatMap((query) =>
			['listTraces', 'dueTraces', 'traceStats'].map((name) => ['read', name, [query]]),
		),
	...['', '0d', '3w', 'NaN', '99999999999d', 1e300, Number.MAX_SAFE_INTEGER, null, '2h '].map(
		(within) => ['read', 'dueTraces', [{ within, limit: 1 }]],
	),
	...[-1, '5', null, 1e300].map((halfLifeDays) => ['read', 'traceStats', [{ halfLifeDays }]]),
	['read', 'traceStats', [{ withSoulId: 2, includeRetired: true }]],
	...['call mira', 'cal*', '*', '"call"', 'call -mira', '\0', 'x'.repeat(200)].map((query) => [
		'read',
		'searchTraces',
		[{ query, limit: 2 }],
	]),
	...[undefined, null, 5].map((query) => ['read', 'searchTraces', [{ query, limit: 2 }]]),

	// Shards.
	...['pending', 'odd', '', null].flatMap((status) => [
		['read', 'listShards', [{ status }]],
		['read', 'listShardsPage', [{ status, limit: 2 }]],
		['read', 'searchShardsPage', ['diffs', { status, limit: 2 }]],
	]),
	...[Number.NaN, 0.5, 1e10, '2', null].map((limit) => ['read', 'listShardsPage', [{ limit }]]),
	['write', 'dropShard', [{ content: 'x', source: 'chat', soulIds: [] }]],
	['write', 'dropShard', [{ content: 'x', source: '', soulIds: [1] }]],
	[
		'write',
		'dropShard',
		[{ content: 'x', source: 'chat', soulIds: [1, 1], ref: '', tags: ['', ' A ', 'a'] }],
	],
	['write', 'revealShards', [[]]],
	...[
		'ghp_abcdefghijklmnopqrstuvwxyz0123456789',
		'xghp_abcdefghijklmnopqrstuvwxyz0123456789',
		'api_key = "abc-DEF_123456"',
	]
		.concat(
			'Token: a b',
			'password:hunter2hunter2',
			'my password is short',
			'sk-abcdefghijklmnopqrstuv',
			'AKIAABCDEFGHIJKLMNOP',
		)
		.concat(
			'-----BEGIN PRIVATE KEY-----',
			'Bearer abcdefghijklmnopqrstuvwxyz',
			'a secret=abcdefgh1234, or not',
		)
		.map((content) => ['write', 'dropShard', [{ content, source: 'chat', soulIds: [1] }]]),

	// Levels.
	['write', 'revertLevelUp', [2]],
	[
		'write',
		'levelUp',
		[
			1,
			{
				newEssence: 'Reads intent first.',
				consolidations: [],
				promotedTraitIds: [1, 2, 3],
				carriedTraitIds: [4, 5, 6],
			},
			{ strict: true },
		],
	],
	[
		'write',
		'levelUp',
		[
			1,
			{
				newEssence: 'Reads intent first.',
				consolidations: [],
				promotedTraitIds: [1, 2, 3],
				carriedTraitIds: [4, 5, 6],
			},
		],
	],
	['read', 'getLevelHistory', [1]],
	['write', 'revertLevelUp', [1]],
	[
		'write',
		'refineWithEvidence',
		[
			{
				soulId: 1,
				action: 'add',
				principle: 'Backed',
				provenance: 'seen',
				shardIds: [6, 7],
				readiness: 'legacy',
			},
		],
	],
	['read', 'getSoulProfile', [1, { readiness: 'converged', minSpreadDays: 1 }]],
	['read', 'getSoulProfile', [1, { readiness: 'legacy' }]],

	// Tools.
	tool('observeSoul', { action: 'drop', content: 'Quiet', source: 'chat', soulIds: ['Twin'] }),
	tool('observeSoul', {
		action: 'drop',
		content: 'Quiet',
		source: 'chat',
		soulIds: ['mentor', 'ext:none'],
	}),
	tool('observeSoul', {
		action: 'drop_batch',
		traceIds: [3],
		tz: 'UTC',
		shards: [{ content: 'Batch', source: 'chat', soulIds: [1], occurredAt: '2025-01-01' }],
	}),
	...[[1, 2], [], undefined].map((shardIds) => tool('observeSoul', { action: 'reveal', shardIds })),
	tool('observeSoul', { action: 'supersede', id: 8 }),
	tool('observeSoul', { action: 'supersede', id: 8, by: 9 }),
	tool('observeSoul', { action: 'supersede', id: 10, by: 8 }),
	tool('observeSoul', { action: 'supersede', id: 10, by: 10 }),
	tool('observeSoul', { action: 'retract', id: 8, reason: 'again' }),
	tool('observeSoul', { action: 'retract', id: 10, reason: ' ' }),
	tool('observeSoul', { action: 'retract', id: 10, reason: 'wrong' }),
	tool('observeSoul', { action: 'show', id: 10 }),
	tool('observeSoul', { action: 'history', id: 10 }),
	...['list', 'maintenance', 'readiness'].map((view) =>
		tool('reviewSouls', { view, readiness: 'legacy' }),
	),
	tool('refineSoul', { action: 'cite_shard', shardId: 7, traitId: 4 }),
	tool('refineSoul', { action: 'cite_shard', shardId: 7 }),
	tool('refineSoul', { action: 'stamp_attuned', soulId: 1 }),
	tool('levelUpSoul', { action: 'validate', soulId: 1 }),
	tool('levelUpSoul', { action: 'validate', soulId: 2, plan: { newEssence: '' } }),
	tool('levelUpSoul', { action: 'revert', soulId: 1 }),
	tool('manageSoul', { action: 'retire', soulId: 3 }),
	tool('manageSoul', { action: 'awaken', soulId: 3 }),
	tool('manageSoul', { action: 'awaken', soulId: 3 }),
	...['strict', 'readiness', 'x'].map((key) => tool('manageSoul', { action: 'config_get', key })),
	tool('manageSoul', { action: 'config_set', key: 'strict', value: 'maybe' }),
	tool('manageSoul', { action: 'config_set', key: 'readiness', value: 'maybe' }),
	...['chain', 'history', 'show'].map((view) => tool('reviewTraces', { view, id: 2 })),
	tool('reviewTraces', { view: 'chain' }),
	tool('reviewTraces', { view: 'changed' }),
	tool('reviewTraces', { view: 'stats', withSoul: 'mentor' }),
	tool('traceSoul', {
		action: 'record_batch',
		items: [{ text: 'One', soul: 'mentor' }, 5],
		batchLines: [2, 3],
	}),
	tool('traceSoul', { action: 'cite', id: 3, shardId: 9 }),

	// A list of one name is not that name.
	trace({ souls: [{ soulId: 1, role: ['owner'] }] }),
	trace({ settle: { as: ['done'], reason: 'x' } }),
	['write', 'settleTrace', [3, { as: ['done'], reason: 'x' }]],
	['read', 'listTraces', [{ state: ['open'], limit: 1 }]],
	['read', 'listTraces', [{ role: ['owner'], limit: 1 }]],
	['read', 'renderSoul', [1, { order: ['density'], traces: ['due'] }]],
	['read', 'getSoulProfile', [2, { readiness: ['legacy'] }]],
	['write', 'setSoulsConfig', [['strict'], 'true']],
	['write', 'setSoulsConfig', ['strict', ['true']]],
	['write', 'setSoulsConfig', ['readiness', ['legacy']]],
	tool('reviewSouls', { view: ['list'] }),
	tool('manageSoul', { action: ['config_list'] }),

	// Helpers for those who define tools of their own.
	helper('toolNeedsClarification', 'choose', 'Which one?', ['soulId'], {
		next: [],
		entities: [{ id: 1 }],
	}),
	helper('toolNeedsClarification', 'choose', 'Which one?', ['soulId']),
	helper('toolSuccess', 'Done', { a: 1 }),
	helper('toolSuccess', 'Done', { a: 1 }, { warnings: ['w'], next: ['n'] }),
	helper('toolNoOp', 'Nothing', {}),
	helper('toolFailure', 'domain', 'code', 'Summary', 'Message', { recovery: 'Retry' }),
	helper('toolWarning', 'code', 'Message'),
	helper('toTraceRef', { id: 3, text: 'é'.repeat(100) }),
	helper('toShardRef', { id: 3, content: 'c'.repeat(100) }),
	helper('toSoulRef', { id: 3, name: 'Fox' }),
	helper('toTraitRef', { id: 3, principle: 'p' }),
	...['toShardIdRef', 'toSoulIdRef', 'toTraitIdRef'].map((name) => helper(name, 4)),
	...[0, 1, 2].map((count) => helper('summarizeCount', count, 'soul')),
	helper('enumSchema', ['a', 'b'], 'A choice'),
	helper('objectSchema', { a: { type: 'string' } }, ['a'], 'An object'),
	helper('oneOfSchema', [{ type: 'string' }], 'Either'),
	...[
		'string',
		'number',
		'integer',
		'boolean',
		'stringArray',
		'integerArray',
		'nullableString',
	].map((kind) => helper(`${kind}Schema`, 'Words')),
	helper('summarizeCount', 2, 'match', 'matches'),

	// The catalogue, as far as it needs no network.
	ether('mapEntryRow', {
		id: 1,
		source_id: 's',
		external_id: 'e',
		name: 'n',
		description: 'd',
		content: 'c',
		category: null,
		tags: '["a"]',
		metadata: '{"k":1}',
		fetched_at: 5,
	}),
	ether('mapEntryRow', { id: 1, tags: 'broken', metadata: '' }),
	...[
		'',
		'a,b',
		'a,b\n',
		'\n\na,b\n\n1,2\n\n',
		'act,prompt\nA,"x\n""y"""\n',
		'act,prompt\r\nA,"open',
		'act,prompt\nA,B,C\nD\n',
		'act,prompt\n"A"x,B',
	].map((text) => ether('parseCsvSource', text)),
	...['', '[]', '{}', '[{"name":"n","content":"c"}]', '[1]'].map((text) =>
		ether('parseJsonSource', text),
	),
];
