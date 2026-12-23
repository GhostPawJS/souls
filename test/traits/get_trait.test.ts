import { ok, strictEqual } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { addTrait, createSoul, getTrait, type SoulsDb } from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('getTrait', () => {
	it('returns trait by id', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const trait = addTrait(db, soul.id, { principle: 'P.', provenance: 'Evidence.' });
		const found = getTrait(db, trait.id);
		ok(found);
		strictEqual(found.principle, 'P.');
	});

	it('returns undefined for unknown id', () => {
		strictEqual(getTrait(db, 9999), undefined);
	});
});
