import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { createSoul, dropShard } from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

async function stored(content: string): Promise<string> {
	const db = await createInitializedSoulsDb();
	const { id } = createSoul(db, { name: 'A', essence: 'E', description: 'D' });
	return dropShard(db, { content, source: 'test', soulIds: [id] }).shard.content;
}

describe('stored shard content', () => {
	it('trims whitespace', async () => {
		strictEqual(await stored('  hello  '), 'hello');
	});

	it('collapses internal whitespace', async () => {
		strictEqual(await stored('hello   world'), 'hello world');
	});
});
