// Sends the same MCP conversation to two servers and compares every reply line.
// A native candidate needs FROZEN_CLOCK, see cli.mjs.
// Usage: node test/parity/mcp.mjs <candidate> <reference.js>
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
const { FROZEN_CLOCK } = process.env;
const frozenLibrary = FROZEN_CLOCK ? resolve(FROZEN_CLOCK) : '';
const meta = {
	'io.modelcontextprotocol/protocolVersion': '2026-07-28',
	'io.modelcontextprotocol/clientCapabilities': {},
};
const request = (method, params, id = 1) =>
	JSON.stringify({ jsonrpc: '2.0', id, method, ...(params === undefined ? {} : { params }) });
const call = (name, args, extra = {}) =>
	request('tools/call', { name, ...(args === undefined ? {} : { arguments: args }), ...extra });
const before = [
	request('tools/list'),
	request('ping'),
	request('initialize', { protocolVersion: 'x' }),
	'nope',
	'',
	'[]',
	'1',
	'{}',
	'{"jsonrpc":"2.0","method":"x"}',
	'{"jsonrpc":"2.0","id":{},"method":"x"}',
	'{"jsonrpc":"2.0","id":null,"method":"ping"}',
	request('ping', []),
	request('ping', 5),
];
const calls = [
	call('manage_soul', { action: 'create', name: 'Fox', essence: 'Clever 😀', description: 'd' }),
	call('manage_soul', { action: 'create', name: 'Fox', essence: 'Clever', description: 'd' }),
	call('manage_soul', { action: 'create' }),
	call('manage_soul', { action: 'nope' }),
	call('manage_soul', {}),
	call('manage_soul'),
	call('manage_soul', null),
	call('manage_soul', []),
	call('manage_soul', { action: 'update', soulId: 'Fox', essence: 'Wise', operator: 'me' }),
	call('manage_soul', { action: 'update', soulId: 9, essence: 'Wise' }),
	call('review_souls', { view: 'list' }),
	call('review_souls', { view: 'maintenance' }),
	call('review_souls', { view: 'x' }),
	call('observe_soul', { action: 'drop', content: 'Tests first.', source: 'a', soulIds: [1] }),
	call('observe_soul', {
		action: 'drop',
		content: 'Tests first.',
		source: 'a',
		soulIds: ['Fox', 7],
	}),
	call('observe_soul', { action: 'drop_batch', shards: [{ content: 5 }] }),
	call('observe_soul', { action: 'reveal', shardIds: [1] }),
	call('search_souls', { query: 'tests' }),
	call('search_souls', { query: '"' }),
	call('search_souls', {}),
	call('refine_soul', {
		action: 'add_trait',
		soulId: 1,
		principle: 'Test first.',
		provenance: 'p',
	}),
	call('refine_soul', { action: 'cite_shard', traitId: 1, shardId: 1 }),
	call('refine_soul', { action: 'cite_shard', traitId: 1, shardId: 5 }),
	call('inspect_souls_item', { soulId: 'Fox' }),
	call('inspect_souls_item', { soulId: 'Wolf' }),
	call('inspect_souls_item', { soulId: 1.5 }),
	call('level_up_soul', { action: 'validate', soulId: 1, plan: { newEssence: 'x' } }),
	call('level_up_soul', {
		action: 'execute',
		soulId: 1,
		plan: { newEssence: 'Wiser.', consolidations: [], promotions: [1], carried: [] },
	}),
	call('level_up_soul', { action: 'revert', soulId: 1 }),
	call('trace_soul', { action: 'record', text: 'Review', souls: [{ soul: 'Fox' }], dueAt: '+3d' }),
	call('trace_soul', { action: 'record', text: '', souls: [] }),
	call('trace_soul', { action: 'settle', id: 1, as: 'done', reason: 'Did it.' }),
	call('trace_soul', { action: 'settle', id: 1, as: 'done', reason: 'Did it.' }),
	call('trace_soul', { action: 'roll', id: 1 }),
	call('trace_soul', { action: 'record_batch', items: [{ text: 'a', souls: [{ soul: 1 }] }, {}] }),
	call('review_traces', { view: 'list' }),
	call('review_traces', { view: 'search', query: 'review' }),
	call('review_traces', { view: 'stats' }),
	call('review_traces', { view: 'history', id: 1 }),
	call('review_traces', { view: 'chain', id: 5 }),
	call('nope', {}),
	request('tools/call', {}),
	request('tools/call'),
	request('resources/list'),
	request('ping', {}, 'text'),
	request('ping', {}, 1.5),
	call('search_souls', { query: 'tests' }, { _meta: meta }),
	request('tools/list', { _meta: meta }),
	request('server/discover', { _meta: meta }),
	request('server/discover'),
	request('initialize', { _meta: meta }),
	request('ping', { _meta: { ...meta, 'io.modelcontextprotocol/protocolVersion': '1999' } }),
	request('ping', { _meta: { 'io.modelcontextprotocol/protocolVersion': '2025-06-18' } }),
	request('ping', { _meta: { 'io.modelcontextprotocol/protocolVersion': 5 } }),
];
let failures = 0;
let total = 0;
for (const [label, db] of [
	['file', ['--db', 'x/souls.db']],
	['memory', ['--db', ':memory:']],
]) {
	const lines = [...before, ...calls].join('\n');
	const [a, b] = [candidate, reference].map((file) => {
		const cwd = mkdtempSync(join(tmpdir(), 'souls-mcp-'));
		const [bin, args] = file.endsWith('.js')
			? [process.execPath, ['--import', frozen, file]]
			: [file, []];
		const result = spawnSync(bin, [...args, ...db, 'mcp'], {
			cwd,
			input: lines,
			encoding: 'utf8',
			env: {
				PATH: process.env.PATH,
				HOME: cwd,
				TZ: 'UTC',
				SOULS_TEST_NOW: '1780000000000',
				DYLD_INSERT_LIBRARIES: frozenLibrary,
				LD_PRELOAD: frozenLibrary,
			},
		});
		rmSync(cwd, { recursive: true });
		return { lines: result.stdout.split('\n'), stderr: result.stderr, status: result.status };
	});
	total += b.lines.length;
	for (let index = 0; index < Math.max(a.lines.length, b.lines.length); index++) {
		if (a.lines[index] === b.lines[index]) continue;
		if (++failures > 8) break;
		const [x, y] = [a.lines[index] ?? '', b.lines[index] ?? ''];
		let at = 0;
		while (x[at] === y[at]) at++;
		console.log(
			`✗ ${label} line ${index} at ${at}\n  new: ${x.slice(Math.max(0, at - 80), at + 160)}\n  old: ${y.slice(Math.max(0, at - 80), at + 160)}`,
		);
	}
	if (a.stderr !== b.stderr || a.status !== b.status) {
		failures++;
		console.log(
			`✗ ${label} stderr/status\n  new: ${a.status} ${a.stderr}\n  old: ${b.status} ${b.stderr}`,
		);
	}
}
console.log(`${total} replies, ${failures} differences`);
process.exitCode = failures ? 1 : 0;
