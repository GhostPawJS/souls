import { ok, throws } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { createSoul, dropShard, type SoulsDb } from '../support/api.ts';
import { getShardOrThrow, SoulsNotFoundError } from '../support/core.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('getShardOrThrow', () => {
	it('returns shard', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const { shard } = dropShard(db, { content: 'Obs', source: 'test', soulIds: [soul.id] });
		ok(getShardOrThrow(db, shard.id));
	});

	it('throws for unknown id', () => {
		throws(() => getShardOrThrow(db, 9999), SoulsNotFoundError);
	});
});
