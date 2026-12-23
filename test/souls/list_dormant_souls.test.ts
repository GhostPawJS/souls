import { strictEqual } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { createSoul, listDormantSouls, retireSoul, type SoulsDb } from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('listDormantSouls', () => {
	it('returns only dormant souls', () => {
		createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const soul2 = createSoul(db, { name: 'Boon', essence: 'E', description: 'D' });
		retireSoul(db, soul2.id);

		const dormant = listDormantSouls(db);
		strictEqual(dormant.length, 1);
		strictEqual(dormant[0]?.name, 'Boon');
	});
});
