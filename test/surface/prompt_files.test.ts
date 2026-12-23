import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';

test('a prompt file is valid UTF-8 and has the hash that was told, wherever the budget cuts', async () => {
	const cwd = mkdtempSync(join(tmpdir(), 'souls-prompt-'));
	const run = (...args: string[]) => runCli([...args, '--db', 'x.db'], { cwd });
	try {
		await run('soul', 'create', 'Ada', '--essence', 'E 😀😀😀😀 e', '--description', 'd');
		for (let budget = 54; budget < 62; budget++) {
			const file = `${budget}.md`;
			const { out } = await run('render', '1', '--into', file, '--budget', String(budget));
			const bytes = readFileSync(join(cwd, file));
			new TextDecoder('utf8', { fatal: true }).decode(bytes);
			const hash = createHash('sha256').update(bytes).digest('hex');
			assert.ok(out.includes(hash), `${budget}: ${out}`);
			const again = await run('render', '1', '--into', file, '--expect-hash', hash);
			assert.equal(again.code, 0);
		}
		// Here a dash is a name like any other.
		assert.equal((await run('render', '1', '--into', '-')).code, 0);
		assert.equal(statSync(join(cwd, '-')).mode & 0o111, 0);
	} finally {
		rmSync(cwd, { recursive: true });
	}
});
