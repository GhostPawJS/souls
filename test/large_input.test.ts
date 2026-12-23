import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { initSoulsTables, read, tools, write } from '@ghostpaw/souls';
import { createSoulsMcpServer } from '@ghostpaw/souls/mcp';
import { runCli } from './support/cli.ts';

const { modernMeta } = await import(new URL('../scripts/guard/config.mjs', import.meta.url).href);

// Lists this long overflow the call stack wherever a loop is really a recursion.
const size = 15_000;
const many = <T>(make: (index: number) => T) => Array.from({ length: size }, (_, at) => make(at));
const shard = (index: number) => ({
	content: `note ${index} on topic ${index % 400}`,
	source: `s${index % 3}`,
	soulIds: [1],
});
const trace = (index: number) => ({
	text: `Call ${index}`,
	souls: [{ soulId: 1, role: 'owner' as const }],
});
const item = (index: number) => ({
	text: `Call ${index}`,
	souls: [{ soul: 'Fox', role: 'owner' }],
});
const open = () => {
	const db = new DatabaseSync(':memory:');
	initSoulsTables(db);
	write.createSoul(db, { name: 'Fox', essence: 'Reads.', description: 'D' });
	return db;
};
const handle = (db: DatabaseSync, name: string, input: unknown) =>
	tools.getSoulsToolByName(name)?.handler(db, input as never) as { ok: boolean; summary: string };

test('long lists of shards stay within the call stack', () => {
	const db = open();
	const dropped = write.dropShards(db, many(shard));
	const ids = dropped.shards.map(({ id }) => id);
	assert.equal(ids.length, size);
	// A page holds a thousand at most.
	assert.equal(read.listShards(db, { limit: size }).length, 1000);
	assert.equal(read.searchShards(db, 'note', { limit: size }).length, 1000);
	assert.equal(write.revealShards(db, ids).length, size);
	assert.ok(handle(db, 'observe_soul', { action: 'drop_batch', shards: many(shard) }).ok);
	assert.ok(handle(db, 'observe_soul', { action: 'reveal', shardIds: ids }).ok);
	const tags = many((at) => `t${at}`);
	assert.equal(write.dropShard(db, { ...shard(0), tags }).shard.tags?.length, size);
	assert.throws(
		() => write.dropShard(db, { ...shard(1), soulIds: ids }),
		/SoulsNotFoundError|not found/i,
	);
	const trait = write.addTrait(db, 1, { principle: 'Notes', provenance: 'seen', shardIds: ids });
	assert.equal(trait.id, 1);
	const plan = { newEssence: 'x', consolidations: [], promotedTraitIds: ids, carriedTraitIds: ids };
	assert.equal(read.validateLevelUpPlan(db, 1, plan).valid, false);
	const consolidations = many((at) => ({
		sourceTraitIds: [at],
		mergedPrinciple: 'x',
		mergedProvenance: 'x',
	}));
	assert.equal(read.validateLevelUpPlan(db, 1, { ...plan, consolidations }).valid, false);
	db.close();
});

test('long lists of traces stay within the call stack', () => {
	const db = open();
	const ids = write.recordTraceBatch(db, many(trace)).map(({ id }) => id);
	assert.equal(read.listTraces(db, { all: true }).traces.length, size);
	assert.equal(read.searchTraces(db, { query: 'call', all: true }).traces.length, size);
	assert.ok(handle(db, 'trace_soul', { action: 'record_batch', items: many(item) }).ok);
	const merged = write.recordTrace(db, { ...trace(0), mergedFrom: ids, reason: 'one for all' });
	assert.equal(merged.mergedFrom?.length, size);
	assert.equal(read.traceChain(db, merged.id).traces.length, size + 1);
	const tags = many((at) => `t${at}`);
	assert.equal(write.tagTrace(db, merged.id, tags).tags.length, size);
	assert.equal(write.untagTrace(db, merged.id, tags, { reason: 'too many' }).tags.length, 0);
	read.listTraces(db, { tags: tags.slice(0, 500) });
	assert.ok(read.traceStats(db, {}));
	db.close();
});

test('long wrong input is described without overflowing', async () => {
	const db = open();
	const wrong = handle(db, 'observe_soul', { action: 'drop_batch', shards: many(() => 5) });
	assert.equal(wrong.ok, false);
	const server = createSoulsMcpServer({ db });
	const request = {
		jsonrpc: '2.0',
		id: 1,
		method: 'tools/call',
		params: {
			_meta: modernMeta,
			name: 'observe_soul',
			arguments: { action: 'drop_batch', shards: many(shard) },
		},
	};
	assert.equal(
		JSON.parse(String(await server.handleLine(JSON.stringify(request)))).result.isError,
		false,
	);
	db.close();
});

test('long files stay within the call stack', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'souls-large-'));
	const db = ['--json', '--db', join(dir, 'test.db')];
	const run = async (args: string[], input = '') => {
		const result = await runCli([...args, ...db], { input });
		assert.equal(result.code, 0, `${args.join(' ').slice(0, 80)}: ${result.err.slice(0, 500)}`);
		return JSON.parse(result.out);
	};
	try {
		await run(['soul', 'create', 'Fox', '--essence', 'Reads.', '--description', 'D']);
		const lines = many((at) => JSON.stringify(shard(at)));
		writeFileSync(join(dir, 'shards.json'), `[${lines.join(',')}]`);
		await run(['shard', 'drop-batch', '--shards', `@${join(dir, 'shards.json')}`]);
		await run(
			['call', 'observe_soul', '-'],
			`{"action":"drop_batch","shards":[${lines.join(',')}]}`,
		);
		writeFileSync(join(dir, 'traces.jsonl'), many((at) => JSON.stringify(item(at))).join('\n'));
		await run(['trace', 'record', '--batch', join(dir, 'traces.jsonl')]);
		assert.equal((await run(['trace', 'list', '--all'])).data.traces.length, size);
	} finally {
		rmSync(dir, { recursive: true });
	}
});
