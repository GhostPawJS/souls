import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { setFlagsFromString } from 'node:v8';
import { runInNewContext } from 'node:vm';
import {
	ether,
	initSoulsTables,
	isSoulsError,
	read,
	SoulsValidationError,
	tools,
	write,
} from '@ghostpaw/souls';

const NOW = 1_790_000_000_000;

function memory() {
	const db = new DatabaseSync(':memory:');
	initSoulsTables(db);
	const { id } = write.createSoul(db, { name: 'Fox', essence: 'E', description: 'D' });
	write.dropShard(db, { content: 'Green tea', source: 'chat', soulIds: [id] });
	write.recordTrace(db, { text: 'Brew tea', souls: [{ soulId: id, role: 'owner' }], dueAt: NOW });
	return db;
}

test('single writes and empty batches join a transaction of the caller', () => {
	const db = memory();
	write.addTrait(db, 1, { principle: 'Brew slowly', provenance: 'Tea' });
	db.exec('BEGIN');
	assert.deepEqual(write.citeShard(db, 1, 1).traitIds, [1]);
	assert.deepEqual(write.dropShards(db, []), { shards: [], crystallizationTriggers: [] });
	const cite = { action: 'cite_shard', shardId: 1, traitId: 1 } as const;
	assert.equal(tools.refineSoulToolHandler(db, cite).ok, true);
	db.exec('ROLLBACK');
	assert.deepEqual(read.listShards(db)[0]?.traitIds, []);
	db.close();
});

test('garbage collection between calls changes no answer and lets forgotten connections go', async () => {
	setFlagsFromString('--expose-gc');
	const collect = runInNewContext('gc') as () => void;
	const turn = () => new Promise((resolve) => setTimeout(resolve, 5));
	const answers = (db: DatabaseSync) => [
		read.getSoulProfile(db, 1, { now: NOW }),
		read.searchShards(db, 'tea'),
		read.dueTraces(db, { now: NOW + 1 }),
	];
	const db = memory();
	const before = answers(db);
	for (let round = 0; round < 5; round++) {
		await turn();
		collect();
		assert.deepEqual(answers(db), before);
	}
	let collected = 0;
	const registry = new FinalizationRegistry(() => collected++);
	for (let index = 0; index < 20; index++) {
		const forgotten = memory();
		answers(forgotten);
		registry.register(forgotten, index);
	}
	for (let round = 0; round < 50 && collected < 12; round++) {
		await turn();
		collect();
	}
	assert.ok(collected >= 12, `${collected} of 20`);
	db.close();
});

test('fields may be getters of an instance', () => {
	const db = memory();
	class Change {
		get slug() {
			return 'fox';
		}
		get externalId() {
			return 'x-1';
		}
	}
	write.updateSoul(db, 1, new Change());
	const { slug, externalId } = read.getSoul(db, 1) ?? {};
	assert.deepEqual([slug, externalId], ['fox', 'x-1']);
	db.close();
});

test('null and NaN are refused with the reason, not taken for something left out', () => {
	const db = memory();
	const refused = (call: () => unknown, message: RegExp) =>
		assert.throws(
			call,
			(error) => error instanceof SoulsValidationError && message.test(error.message),
		);
	const shard = { content: 'Seen', source: 'chat', soulIds: [1] };
	for (const odd of [null, Number.NaN] as number[]) {
		refused(() => read.changedSince(db, odd), /^since: expected timestamp/);
		refused(() => read.dueTraces(db, { now: odd }), /^now: expected timestamp/);
		refused(() => write.dropShard(db, { ...shard, occurredAt: odd }), /occurredAt/);
		refused(() => read.renderPublication(db, 1, { budget: odd }), /^Budget must be/);
	}
	const owner = [{ soulId: 1, role: 'owner' as const }];
	refused(() => write.recordTrace(db, { text: 'W', souls: owner, weight: Number.NaN }), /weight/);
	assert.equal(read.listShards(db).length, 1);
	const marker = null as unknown as string;
	assert.equal(read.diffSoul(db, 1, '-', marker, 'a').markerFound, false);
	db.close();
});

test('null finds nothing, where a missing field asks for everything', () => {
	const db = memory();
	const none = { soulId: null } as never;
	const reads = {
		shards: read.listShards(db, none),
		page: read.listShardsPage(db, none).items,
		found: read.searchShards(db, 'tea', none),
		source: read.listShards(db, { source: null } as never),
		traces: read.listTraces(db, none).traces,
		text: read.listTraces(db, { query: null } as never).traces,
		searched: read.searchTraces(db, { query: 'tea', soulId: null } as never).traces,
		due: read.dueTraces(db, { soulId: null, now: NOW } as never),
		revisions: read.getRevisionHistory(db, none),
		changes: read.getRevisionHistory(db, { traitId: null } as never),
		sources: read.shardCountsBySource(db, null as never),
		tags: read.shardCountsByTag(db, null as never),
		weights: read.traceStats(db, none).weights,
		traits: read.listTraits(db, 1, { status: null } as never),
	};
	for (const [name, found] of Object.entries(reads)) assert.deepEqual(found, [], name);
	db.close();
});

test('null where something is required changes nothing', () => {
	const db = memory();
	write.addTrait(db, 1, { principle: 'Brew slowly', provenance: 'Tea' });
	const evidence = { soulId: 1, traitId: 1, principle: 'P', provenance: 'p', shardIds: [1] };
	const rows = () =>
		['souls', 'soul_traits', 'soul_revisions', 'soul_traces', 'soul_reviews'].map((table) =>
			db.prepare(`SELECT * FROM ${table}`).all(),
		);
	const before = rows();
	const refused: Record<string, () => unknown> = {
		name: () => write.updateSoul(db, 1, { name: null } as never),
		essence: () => write.updateSoul(db, 1, { essence: null } as never),
		description: () => write.updateSoul(db, 1, { description: null } as never),
		update: () => write.updateSoul(db, 1, null as never),
		principle: () => write.reviseTrait(db, 1, { principle: null } as never),
		provenance: () => write.reviseTrait(db, 1, { provenance: null } as never),
		shardIds: () => write.refineWithEvidence(db, { ...evidence, shardIds: null } as never),
		revision: () => write.refineWithEvidence(db, { ...evidence, expectedRevision: null } as never),
		roll: () => write.rollTrace(db, 1, null as never),
		tags: () => write.tagTrace(db, 1, null as never),
		review: () => write.reviewNoChange(db, 1, null as never),
		merged: () => write.reviseTrace(db, 1, { mergedFrom: null, reason: 'r' } as never),
		filter: () => read.listShards(db, { tags: 'tea' } as never),
		role: () => read.listTraces(db, { role: null } as never),
		hash: () => read.renderPublication(db, 1, { into: 'none.md', expectHash: null } as never),
	};
	for (const [name, run] of Object.entries(refused)) assert.throws(run, isSoulsError, name);
	assert.deepEqual(rows(), before);
	db.close();
});

test('ids beyond 32 bits stay whole in lists of ids', () => {
	const db = memory();
	const id = 2 ** 32 + 2;
	db.prepare(
		"INSERT INTO souls (id, name, essence, description, created_at, updated_at) VALUES (?, 'Far', 'E', 'D', 1, 1)",
	).run(id);
	const { shard } = write.dropShard(db, { content: 'Far tea', source: 's', soulIds: [1, id] });
	assert.deepEqual(shard.soulIds, [1, id]);
	assert.deepEqual(read.listShards(db, { soulId: id })[0]?.soulIds, [1, id]);
	db.close();
});

test('what is switched off with a condition is left out', () => {
	const db = memory();
	const off = false as never;
	assert.doesNotMatch(read.renderSoul(db, 1, { traces: off }), /commitments/);
	assert.match(read.renderSoul(db, 1, { traces: 'open' }), /commitments/);
	const { text, exists } = read.renderPublication(db, 1, { traces: off, into: off });
	assert.doesNotMatch(text, /commitments/);
	assert.equal(exists, false);
	const souls = [{ soulId: 1, role: 'owner' as const }];
	assert.equal(write.recordTrace(db, { text: 'Rinse', souls, settle: off }).state, 'open');
	assert.equal(read.formatEvidence(db, 1, { query: off }).pendingCount, 1);
	ether.initEtherTables(db);
	assert.equal(ether.countEntries(db, off), 0);
	assert.deepEqual(ether.search(db, 'tea', { category: off, sourceId: off }), []);
	db.close();
});

test('a time that could not be read back changes nothing', () => {
	const db = memory();
	write.addTrait(db, 1, { principle: 'Brew slowly', provenance: 'Tea' });
	const stored = () =>
		['souls', 'soul_traits', 'soul_shards', 'shard_citations'].map((name) =>
			db.prepare(`SELECT * FROM ${name}`).all(),
		);
	const before = stored();
	const now = 1.7e18; // in nanoseconds
	const bo = { name: 'Bo', essence: 'E', description: 'D' };
	for (const late of [
		() => write.createSoul(db, { ...bo, now }),
		() => write.retireSoul(db, 1, { now }),
		() => write.stampAttuned(db, 1, { now }),
		() => write.revertTrait(db, 1, { now }),
		() => write.citeShard(db, 1, 1, { now }),
	]) {
		assert.throws(late, /too large to be represented as a JavaScript number: 1700000000000000000/);
		assert.deepEqual(stored(), before);
	}
});
