import { throws } from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { createSoul, dropShard, type SoulsDb, SoulsValidationError } from '../support/api.ts';
import { createInitializedSoulsDb } from '../support/db.ts';

let db: SoulsDb;
let soulIds: number[];

beforeEach(async () => {
	db = await createInitializedSoulsDb();
	soulIds = [createSoul(db, { name: 'A', essence: 'E', description: 'D' }).id];
});

describe('shard content', () => {
	it('throws on empty content', () => {
		throws(() => dropShard(db, { content: '', source: 'test', soulIds }), SoulsValidationError);
	});
});

describe('shard source', () => {
	it('throws on empty source', () => {
		throws(() => dropShard(db, { content: 'Seen', source: '', soulIds }), SoulsValidationError);
	});
});

describe('soul ids', () => {
	it('throws on empty array', () => {
		throws(
			() => dropShard(db, { content: 'Seen', source: 'test', soulIds: [] }),
			SoulsValidationError,
		);
	});
});
