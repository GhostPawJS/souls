import { strictEqual } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { createSoul, dropShard, revealShards, type SoulsDb } from '../support/api.ts';
import { getShardOrThrow } from '../support/core.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('revealShards', () => {
	it('unseals deferred shards', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const { shard } = dropShard(db, {
			content: 'Observation.',
			source: 'test',
			soulIds: [soul.id],
			sealed: true,
		});
		strictEqual(shard.sealed, true);

		revealShards(db, [shard.id]);
		strictEqual(getShardOrThrow(db, shard.id).sealed, false);
	});
});
