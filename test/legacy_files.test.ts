import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { initSoulsTables, read, write } from '@ghostpaw/souls';

// Filled by those releases themselves; test/parity/migrate.mjs compares many commands on them.
const files: Record<string, string[]> = JSON.parse(
	readFileSync(new URL('./fixtures/legacy_files.json', import.meta.url), 'utf8'),
);

for (const [release, statements] of Object.entries(files))
	test(`a file of ${release} is upgraded and used`, () => {
		const db = new DatabaseSync(':memory:');
		db.exec('PRAGMA foreign_keys=OFF');
		for (const sql of statements) db.exec(sql);
		db.exec('PRAGMA foreign_keys=ON');
		initSoulsTables(db);
		initSoulsTables(db);
		assert.equal(read.getSoul(db, 1)?.level, 2);
		assert.deepEqual(
			read.listTraits(db, 1, { status: 'active' }).map(({ id }) => id),
			[3, 4],
		);
		assert.equal(read.searchShards(db, 'why').length, 3);
		assert.equal(read.listTraces(db).total, release === 'v0.4.5' ? 0 : 1);
		write.recordTrace(db, { text: 'Call back', souls: [{ soulId: 1, role: 'owner' }] });
		write.revertLevelUp(db, 1);
		assert.equal(read.getSoul(db, 1)?.essence, 'Reads intent.');
		assert.equal(read.countActiveTraits(db, 1), 3);
		assert.deepEqual(db.prepare('PRAGMA foreign_key_check').all(), []);
		db.close();
	});
