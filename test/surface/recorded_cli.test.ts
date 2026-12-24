import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { clockIsFixed, runCli } from '../support/cli.ts';

// Recorded by `test/parity/cli.mjs`: one folder, one command after the other.
type Step = [
	now: number,
	args: string[],
	input: string,
	env: Record<string, string>,
	code: number,
	out: string,
	err: string,
];
const { files, steps }: { files: Record<string, string>; steps: Step[] } = JSON.parse(
	readFileSync(new URL('./recorded_cli.json', import.meta.url), 'utf8'),
);

test('the command line answers as 0.6.3 did', { skip: clockIsFixed }, async () => {
	const home = mkdtempSync(join(tmpdir(), 'souls-recorded-'));
	const real = realpathSync(home);
	const { version } = JSON.parse(readFileSync('package.json', 'utf8'));
	const scrub = (text: string) =>
		text
			.replaceAll(real, '<cwd>')
			.replaceAll(home, '<cwd>')
			.replaceAll(version, '0.6.3')
			.replace(/\((npm|binary, [a-z0-9-]+|library)\)/g, '(<variant>)')
			.replace(/"variant":"\w+"/g, '<variant>');
	for (const [name, content] of Object.entries(files)) writeFileSync(join(home, name), content);
	const inherited = Object.keys(process.env).filter((name) => name.startsWith('GHOSTPAW_'));
	const nothing = Object.fromEntries(inherited.map((name) => [name, undefined]));
	try {
		for (const [now, args, input, env, code, out, err] of steps) {
			const result = await runCli(args, {
				input,
				cwd: home,
				now,
				env: { ...nothing, HOME: home, TZ: 'Europe/Berlin', ...env },
			});
			assert.deepEqual(
				{ code: result.code, out: scrub(result.out), err: scrub(result.err) },
				{ code, out, err },
				args.join(' '),
			);
		}
	} finally {
		rmSync(home, { recursive: true });
	}
});
