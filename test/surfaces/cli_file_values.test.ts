import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';
import { readFileValue } from '../support/core.ts';

const create = (essence: string, ...rest: string[]) => [
	'soul',
	'create',
	'@/etc/passwd',
	'--essence',
	essence,
	'--description',
	'@@kept',
	...rest,
];

test('CLI values are literal unless the argument is file-capable', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'cli-file-values-'));
	const run = (args: string[]) => runCli([...args, '--db', join(dir, 'souls.db')]);
	try {
		const file = join(dir, 'body.md');
		writeFileSync(file, 'body from file\n');
		const literal = await run(create(`@${file}`, '--json'));
		assert.equal(literal.code, 0, literal.err);
		const input = JSON.stringify(JSON.parse(literal.out));
		assert.ok(input.includes('"name":"@/etc/passwd"'), input);
		assert.ok(input.includes('"description":"@@kept"'), input);
		assert.ok(input.includes('"essence":"body from file\\n"'), input);
		assert.ok(!input.includes('root:'), 'never reads /etc/passwd');
		const escaped = await run(['soul', 'update', '1', '--essence', '@@fox', '--json']);
		assert.ok(JSON.stringify(JSON.parse(escaped.out)).includes('"essence":"@fox"'));
		const empty = await run(create('@'));
		assert.equal(empty.code, 2);
		assert.match(empty.err, /Empty file path for essence; use @@ for a literal leading @/);
		const missing = await run(create(`@${join(dir, 'missing')}`));
		assert.equal(missing.code, 2);
		assert.match(
			missing.err,
			/Cannot read value file for essence: .*missing \(use @@ for a literal leading @\)/,
		);
		assert.doesNotMatch(missing.err, /ENOENT/);
		const directory = await run(create(`@${dir}`));
		assert.equal(directory.code, 2);
		assert.doesNotMatch(directory.err, /EISDIR/);
		const help = await run(['soul', 'create', '--help']);
		assert.match(help.out, /--essence {2}string \(@file, @- stdin, @@ literal @\)/);
		assert.doesNotMatch(help.out, /--description {2}string \(@file/);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test('file-capable values read stdin with @- and strip one @ from @@', async () => {
	assert.equal(readFileValue('@@@x', 'body'), '@@x');
	assert.equal(readFileValue('plain@x', 'body'), 'plain@x');
	const piped = await runCli([...create('@-'), '--db', ':memory:', '--json'], {
		input: 'piped body',
	});
	assert.equal(piped.code, 0, piped.err);
	assert.equal(JSON.parse(piped.out).data.soul.essence, 'piped body');
});
