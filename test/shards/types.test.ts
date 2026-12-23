import { deepStrictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { createSoul, dropShard, listShards } from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

describe('shard statuses', () => {
	it('are pending and faded', async () => {
		const db = await createInitializedSoulsDb();
		const soul = createSoul(db, { name: 'A', essence: 'E', description: 'D' });
		for (const content of ['one', 'two'])
			dropShard(db, { content, source: 'test', soulIds: [soul.id] });
		db.exec("UPDATE soul_shards SET status = 'faded' WHERE id = 1");
		deepStrictEqual(
			(['pending', 'faded'] as const).map((status) => listShards(db, { status }).map((s) => s.id)),
			[[2], [1]],
		);
	});
});
