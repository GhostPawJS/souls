import { ok, throws } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { addTrait, createSoul, type SoulsDb } from '../support/api.ts';
import { getTraitOrThrow, SoulsNotFoundError } from '../support/core.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('getTraitOrThrow', () => {
	it('returns trait', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const trait = addTrait(db, soul.id, { principle: 'P.', provenance: 'Evidence.' });
		ok(getTraitOrThrow(db, trait.id));
	});

	it('throws for unknown id', () => {
		throws(() => getTraitOrThrow(db, 9999), SoulsNotFoundError);
	});
});
