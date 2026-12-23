import { strictEqual, throws } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import {
	addTrait,
	createSoul,
	reactivateTrait,
	revertTrait,
	type SoulsDb,
	SoulsStateError,
} from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('reactivateTrait', () => {
	it('restores a reverted trait to active', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const trait = addTrait(db, soul.id, { principle: 'P.', provenance: 'Evidence.' });
		revertTrait(db, trait.id);
		const reactivated = reactivateTrait(db, trait.id);
		strictEqual(reactivated.status, 'active');
	});

	it('throws if already active', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const trait = addTrait(db, soul.id, { principle: 'P.', provenance: 'Evidence.' });
		throws(() => reactivateTrait(db, trait.id), SoulsStateError);
	});
});
