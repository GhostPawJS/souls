import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import * as souls from '@ghostpaw/souls';
import { call, isSame } from './support/replay.ts';

// Recorded by `test/parity/library.mjs`: one database, one call after the other.
type Entry = [clock: number, group: string, name: string, args: unknown[], answer: unknown];
const read = (path: string) => JSON.parse(readFileSync(new URL(path, import.meta.url), 'utf8'));
const { rows } = await import(new URL('./parity/database.mjs', import.meta.url).href);

test('the library answers as 0.6.3 did', () => {
	const home = mkdtempSync(join(tmpdir(), 'souls-recorded-'));
	const real = realpathSync(home);
	const json = (value: unknown) => JSON.parse(JSON.stringify(value).replaceAll(real, '<home>'));
	const before = process.cwd();
	const { now } = Date;
	const db = new DatabaseSync(':memory:');
	souls.initSoulsTables(db);
	const entries: Entry[] = read('./recorded_library.json');
	const [, stored] = entries.pop() as unknown as [string, unknown];
	try {
		process.chdir(home);
		for (const [clock, group, name, args, answer] of entries) {
			Date.now = () => clock;
			// Files show again in what later calls say about them.
			const { files: _files, ...expected } = answer as { files?: unknown };
			const got = json(call(souls, db, group, name, args));
			const isBlank = !(args[0] as { query?: string })?.query?.trim();
			// 0.6.3 sometimes says how it would have searched for nothing, and sometimes does not.
			const told = isBlank ? got.value?.data?.mode : undefined;
			if (told) got.value.data.mode = 'substring';
			if (isBlank && name === 'searchTraces' && got.value) got.value.mode = 'substring';
			if (!isSame(got, expected))
				assert.deepEqual(got, expected, `${name}(${JSON.stringify(args)})`);
		}
		assert.deepEqual(json(rows(db)), stored);
	} finally {
		Date.now = now;
		process.chdir(before);
		rmSync(home, { recursive: true });
		db.close();
	}
});
