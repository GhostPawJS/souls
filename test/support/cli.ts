/**
 * Drives the command line as a user does: a real process with real streams and exit codes.
 * `SOULS_CLI` selects the program, so one suite covers the npm build and the native binary.
 */
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve as absolute, join } from 'node:path';
import type { Readable, Writable } from 'node:stream';
import { fileURLToPath } from 'node:url';
import type { SharedSoulsDb } from './db.ts';

const at = (path: string) => fileURLToPath(new URL(path, import.meta.url));
export const program = process.env.SOULS_CLI
	? absolute(process.env.SOULS_CLI)
	: at('../../dist/cli.js');
export const isNative = !program.endsWith('.js');
/** The program and the arguments that come before those of the command line. */
export const [command, ...prefix] = (isNative ? [program] : [process.execPath, program]) as [
	string,
	...string[],
];

/** Reason to skip tests that pin the clock: nothing can be loaded into a static executable. */
export const clockIsFixed =
	process.env.SOULS_CLI_STATIC !== undefined && 'a static executable has only the real clock';

// A command without a database would take the one of whoever runs the tests.
const home = mkdtempSync(join(tmpdir(), 'souls-home-'));
process.once('exit', () => rmSync(home, { recursive: true, force: true }));
const own = { HOME: home, GHOSTPAW_SOULS_DB: undefined };

export interface CliOptions {
	input?: string | Uint8Array;
	/** What the program writes to instead of a pipe. */
	stdout?: number;
	cwd?: string;
	env?: Record<string, string | undefined>;
	/** Pins the wall clock; the native binary needs the library built by `dune build @clock`. */
	now?: number;
}
export interface CliResult {
	code: number | null;
	out: string;
	err: string;
}

function frozen(now: number): Record<string, string | undefined> {
	const library = at('../../_build/default/test/frozen_clock.so');
	const clock = isNative
		? { DYLD_INSERT_LIBRARIES: library, LD_PRELOAD: library }
		: { NODE_OPTIONS: `--import=${new URL('../parity/frozen_clock.mjs', import.meta.url).href}` };
	return { ...clock, SOULS_TEST_NOW: String(now) };
}

export function runCli(args: readonly string[], options: CliOptions = {}): Promise<CliResult> {
	const { input = '', stdout = 'pipe', cwd = process.cwd(), env = {}, now } = options;
	return new Promise((resolve, reject) => {
		const child = spawn(command, [...prefix, ...args], {
			cwd,
			env: { ...process.env, ...own, ...(now === undefined ? {} : frozen(now)), ...env },
			stdio: ['pipe', stdout, 'pipe'],
		});
		const result: CliResult = { code: null, out: '', err: '' };
		child.stdout?.setEncoding('utf8').on('data', (text) => {
			result.out += text;
		});
		child.stderr?.setEncoding('utf8').on('data', (text) => {
			result.err += text;
		});
		child.on('error', reject);
		child.on('close', (code) => resolve({ ...result, code }));
		// A command that needs no input may exit first.
		child.stdin?.on('error', () => {});
		child.stdin?.end(input);
	});
}

/** Streams, and a file database that the command is to use. */
export interface ToolCliOptions {
	stdin?: Readable;
	stdout?: Writable;
	stderr?: Writable;
	db?: SharedSoulsDb;
}

/** Runs a command with the streams of the test, and gives its exit code. */
export async function runToolCli(args: string[], options: ToolCliOptions = {}): Promise<number> {
	const { stdin, stdout, stderr, db } = options;
	const input = stdin ? (await stdin.toArray()).join('') : '';
	const path = db?.location();
	const env = path ? { GHOSTPAW_SOULS_DB: path } : {};
	// The tests call it x.
	const placed = args.map((arg) => (path && arg === '--db=x' ? `--db=${path}` : arg));
	const { code, out, err } = await runCli(placed, { input, env });
	stdout?.write(out);
	stderr?.write(err);
	return code ?? -1;
}
