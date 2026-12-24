import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
	chmodSync,
	mkdirSync,
	mkdtempSync,
	readFileSync,
	readlinkSync,
	rmSync,
	statSync,
	symlinkSync,
	writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { command, prefix, runCli } from '../support/cli.ts';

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

test(
	'a link that cannot be followed is no missing file, and stays',
	{
		skip: process.getuid?.() === 0 && 'root may read everything',
	},
	async () => {
		const cwd = mkdtempSync(join(tmpdir(), 'souls-links-'));
		const run = (...args: string[]) => runCli([...args, '--db', 'x.db'], { cwd });
		try {
			await run('soul', 'create', 'Ada', '--essence', 'E', '--description', 'd');
			mkdirSync(join(cwd, 'locked'));
			writeFileSync(join(cwd, 'locked', 'real.md'), 'Mine');
			const targets = { 'locked.md': 'locked/real.md', 'loop.md': 'loop.md' };
			for (const [link, target] of Object.entries(targets)) symlinkSync(target, join(cwd, link));
			chmodSync(join(cwd, 'locked'), 0);
			for (const [link, target] of Object.entries(targets))
				for (const more of [[], ['--expect-hash', 'none']]) {
					const { code, err } = await run('render', '1', '--into', link, ...more);
					assert.equal(code, 2);
					assert.match(err, /Cannot read file/);
					assert.equal(readlinkSync(join(cwd, link)), target);
				}
			// What a link leads to may be missing like any other file.
			symlinkSync('nowhere.md', join(cwd, 'dangling.md'));
			assert.equal((await run('render', '1', '--into', 'dangling.md')).code, 0);
		} finally {
			chmodSync(join(cwd, 'locked'), 0o700);
			rmSync(cwd, { recursive: true });
		}
	},
);

test('closed streams are no failure, and nothing is printed into a file', () => {
	const cwd = mkdtempSync(join(tmpdir(), 'souls-streams-'));
	const program = [command, ...prefix].map((word) => `'${word}'`).join(' ');
	const run = (words: string) =>
		execFileSync('sh', ['-c', `${program} --db x.db ${words}`], { cwd });
	try {
		run('soul create Ada --essence e --description d <&- >&- 2>&-');
		run('render Ada --into prompt.md <&- >&-');
		assert.match(
			readFileSync(join(cwd, 'prompt.md'), 'utf8'),
			/^<!-- souls:begin -->.+end -->\n?$/s,
		);
		assert.match(String(run('soul list </dev/null')), /1 active soul/);
	} finally {
		rmSync(cwd, { recursive: true });
	}
});
