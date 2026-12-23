import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { createSoul } from './support/api.ts';
import { createInitializedSoulsDb } from './support/db.ts';

const created = async (now?: number) =>
	createSoul(await createInitializedSoulsDb(), {
		name: 'A',
		essence: 'E',
		description: 'D',
		...(now === undefined ? {} : { now }),
	}).createdAt;

describe('the present', () => {
	it('is the given timestamp when provided', async () => {
		strictEqual(await created(42), 42);
	});

	it('is Date.now() when no timestamp is given', async () => {
		const before = Date.now();
		const result = await created();
		const after = Date.now();
		strictEqual(result >= before, true);
		strictEqual(result <= after, true);
	});
});
