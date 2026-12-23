import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { createInitializedSoulsDb } from '../support/db.ts';

describe('installSchema', () => {
	it('creates the souls table', async () => {
		const db = await createInitializedSoulsDb();
		const row = db
			.prepare(`SELECT name FROM sqlite_master WHERE type='table' AND name='souls'`)
			.get<{ name: string }>();
		strictEqual(row?.name, 'souls');
	});

	it('is idempotent', async () => {
		const db = await createInitializedSoulsDb();
		const { installSchema } = await import('../support/core.ts');
		installSchema(db);
		const row = db
			.prepare(`SELECT name FROM sqlite_master WHERE type='table' AND name='souls'`)
			.get<{ name: string }>();
		strictEqual(row?.name, 'souls');
	});
});
