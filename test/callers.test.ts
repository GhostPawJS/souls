import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { setFlagsFromString } from 'node:v8';
import { runInNewContext } from 'node:vm';
import { initSoulsTables, read, SoulsValidationError, tools, write } from '@ghostpaw/souls';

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
