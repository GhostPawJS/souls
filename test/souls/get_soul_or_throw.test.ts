import { ok, throws } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { createSoul, type SoulsDb } from '../support/api.ts';
import { getSoulOrThrow, SoulsNotFoundError } from '../support/core.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('getSoulOrThrow', () => {
	it('returns the soul', () => {
		const soul = createSoul(db, { name: 'Aria', essence: 'E', description: 'D' });
		const found = getSoulOrThrow(db, soul.id);
		ok(found);
	});

	it('throws SoulsNotFoundError for unknown id', () => {
		throws(() => getSoulOrThrow(db, 9999), SoulsNotFoundError);
	});
});
