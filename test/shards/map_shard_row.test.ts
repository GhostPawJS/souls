import { ok, strictEqual } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { createSoul, dropShard, type SoulsDb } from '../support/api.ts';
import { getShardOrThrow } from '../support/core.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('mapShardRow', () => {
	it('maps sealed field to boolean', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const { shard } = dropShard(db, {
			content: 'Obs',
			source: 'test',
			soulIds: [soul.id],
			sealed: true,
		});
		const rec = getShardOrThrow(db, shard.id);
		strictEqual(rec.sealed, true);
		ok(typeof rec.sealed === 'boolean');
	});
});
