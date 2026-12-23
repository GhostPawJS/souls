import { strictEqual, throws } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import {
	addTrait,
	createSoul,
	revertTrait,
	type SoulsDb,
	SoulsStateError,
} from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('revertTrait', () => {
	it('sets status to reverted', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const trait = addTrait(db, soul.id, { principle: 'P.', provenance: 'Evidence.' });
		const reverted = revertTrait(db, trait.id);
		strictEqual(reverted.status, 'reverted');
	});

	it('throws if trait is not active', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const trait = addTrait(db, soul.id, { principle: 'P.', provenance: 'Evidence.' });
		revertTrait(db, trait.id);
		throws(() => revertTrait(db, trait.id), SoulsStateError);
	});
});
