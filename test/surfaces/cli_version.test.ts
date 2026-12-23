import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isNative, runCli } from '../support/cli.ts';
import { soulsVersion } from '../support/core.ts';

const system = process.platform === 'win32' ? 'windows' : process.platform;
const target = `${system}-${process.arch}`;

test('version identifies binary targets and the package entry', async () => {
	const shown = isNative ? `(binary, ${target})` : '(npm)';
	for (const args of [['--version'], ['-v'], ['-V'], ['version']])
		assert.deepEqual(await runCli(args), {
			code: 0,
			out: `souls ${soulsVersion} ${shown}\n`,
			err: '',
		});
});

test('version formats accept every flag order and JSON takes precedence', async () => {
	const machine = {
		name: 'souls',
		version: soulsVersion,
		variant: isNative ? 'binary' : 'npm',
		target,
	};
	for (const alias of ['--version', '-v', '-V'])
		for (const args of [
			[alias, '--short'],
			['--short', alias],
			[alias, '--json'],
			['--json', alias],
			[alias, '--short', '--json'],
			['--json', '--short', alias],
			['--short', alias, '--json'],
		])
			assert.deepEqual(await runCli(args), {
				code: 0,
				out: args.includes('--json') ? `${JSON.stringify(machine)}\n` : `${soulsVersion}\n`,
				err: '',
			});
	assert.match(
		(await runCli(['--help'])).out,
		/Version formats: --version --short, --version --json/,
	);
});
