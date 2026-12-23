import assert from 'node:assert/strict';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { afterEach, test } from 'node:test';
import { resolveSoulsDbPath } from '../support/core.ts';

const previous = process.env.GHOSTPAW_SOULS_DB;
afterEach(() => {
	if (previous === undefined) delete process.env.GHOSTPAW_SOULS_DB;
	else process.env.GHOSTPAW_SOULS_DB = previous;
});

test('database path precedence is flag, environment, home default', () => {
	process.env.GHOSTPAW_SOULS_DB = 'env';
	assert.equal(resolveSoulsDbPath(':memory:'), ':memory:');
	assert.equal(resolveSoulsDbPath(), 'env');
	delete process.env.GHOSTPAW_SOULS_DB;
	assert.equal(resolveSoulsDbPath(), join(homedir(), '.ghostpaw', 'souls.db'));
});

test('empty environment path uses the default', () => {
	delete process.env.GHOSTPAW_SOULS_DB;
	const usual = resolveSoulsDbPath();
	process.env.GHOSTPAW_SOULS_DB = '';
	assert.equal(resolveSoulsDbPath(), usual);
});
