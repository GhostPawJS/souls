import { ok, strictEqual } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import {
	addTrait,
	createSoul,
	type LevelUpPlan,
	levelUpSoulToolHandler,
	type SoulsDb,
} from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;

beforeEach(async () => {
	db = await createInitializedSoulsDb();
});

describe('levelUpSoulToolHandler', () => {
	it('validates a plan', () => {
		const soul = createSoul(db, { name: 'A', essence: 'E', description: 'D' });
		const trait = addTrait(db, soul.id, { principle: 'P', provenance: 'E.' });
		const plan: LevelUpPlan = {
			newEssence: 'New essence.',
			consolidations: [],
			promotedTraitIds: [],
			carriedTraitIds: [trait.id],
		};
		const result = levelUpSoulToolHandler(db, { action: 'validate', soulId: soul.id, plan });
		ok(result.ok);
		if (result.ok) {
			const data = result.data as { valid: boolean };
			ok(data.valid);
		}
	});

	it('executes a valid plan', () => {
		const soul = createSoul(db, { name: 'A', essence: 'E', description: 'D' });
		const trait = addTrait(db, soul.id, { principle: 'P', provenance: 'E.' });
		const plan: LevelUpPlan = {
			newEssence: 'New essence.',
			consolidations: [],
			promotedTraitIds: [],
			carriedTraitIds: [trait.id],
		};
		const result = levelUpSoulToolHandler(db, { action: 'execute', soulId: soul.id, plan });
		ok(result.ok);
		if (result.ok) {
			const data = result.data as { result: { level: number } };
			strictEqual(data.result.level, 2);
		}
	});
});
