import { strictEqual } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { addTrait, createSoul, listTraits, revertTrait, type SoulsDb } from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('listTraits', () => {
	it('lists all traits for a soul', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		addTrait(db, soul.id, { principle: 'P1', provenance: 'E.' });
		addTrait(db, soul.id, { principle: 'P2', provenance: 'E.' });
		strictEqual(listTraits(db, soul.id).length, 2);
	});

	it('filters by status', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const t1 = addTrait(db, soul.id, { principle: 'P1', provenance: 'E.' });
		addTrait(db, soul.id, { principle: 'P2', provenance: 'E.' });
		revertTrait(db, t1.id);

		const active = listTraits(db, soul.id, { status: 'active' });
		strictEqual(active.length, 1);
		strictEqual(active[0]?.principle, 'P2');
	});
});
