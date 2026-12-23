// Upgrades files of earlier releases with both command lines and compares what they say and leave
// behind. A native candidate needs FROZEN_CLOCK, see cli.mjs.
// Usage: node test/parity/migrate.mjs <candidate> <reference.js>
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { differences } from './database.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const { FROZEN_CLOCK } = process.env;
const frozenLibrary = FROZEN_CLOCK ? resolve(FROZEN_CLOCK) : '';
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
const files = JSON.parse(readFileSync(new URL('../fixtures/legacy_files.json', import.meta.url)));
files.foreign = ['CREATE TABLE notes (id INTEGER)', 'INSERT INTO notes VALUES (1)'];
const root = mkdtempSync(join(tmpdir(), 'souls-migrate-'));
const reads = [
	['soul', 'list', '--json'],
	['soul', 'show', 'Fox'],
	['search', 'why', '--json'],
	['trace', 'list', '--json'],
	['trace', 'chain', '1', '--json'],
	['review', 'readiness', '--json'],
	['config', 'list'],
];
const firsts = [
	['soul', 'list'],
	['trace', 'record', 'Call back', '--soul', 'Fox', '--json'],
	['shard', 'drop', 'Asked why', '--source', 'mail', '--soul-ids', '1', '--json'],
	['level', 'revert', '--soul-id', '1', '--json'],
	['shard', 'retract', '--id', '2', '--reason', 'wrong', '--json'],
];
const variants = firsts.flatMap((first) => Object.keys(files).map((name) => [name, first]));
let failures = 0;
for (const [name, first] of variants) {
	const source = join(root, 'source.db');
	rmSync(source, { force: true });
	const db = new DatabaseSync(source);
	db.exec('PRAGMA foreign_keys=OFF');
	for (const sql of files[name]) db.exec(sql);
	db.close();
	const [ours, theirs] = [candidate, reference].map((file, side) => {
		const path = join(root, `${side}.db`);
		for (const suffix of ['', '-wal', '-shm']) rmSync(path + suffix, { force: true });
		copyFileSync(source, path);
		const log = [first, ...reads, ...firsts].map((args) => {
			const isScript = file.endsWith('.js');
			const run = spawnSync(
				isScript ? process.execPath : file,
				[...(isScript ? ['--import', frozen, file] : []), '--db', path, ...args],
				{
					encoding: 'utf8',
					input: '',
					env: {
						PATH: process.env.PATH,
						HOME: root,
						TZ: 'UTC',
						SOULS_TEST_NOW: '1780000000000',
						DYLD_INSERT_LIBRARIES: frozenLibrary,
						LD_PRELOAD: frozenLibrary,
					},
				},
			);
			return `${args.join(' ')} -> ${run.status}\n${run.stdout}${run.stderr}`.replaceAll(
				path,
				'<db>',
			);
		});
		return { path, log };
	});
	const problems = ours.log
		.flatMap((entry, index) =>
			entry === theirs.log[index] ? [] : [`new: ${entry}\nold: ${theirs.log[index]}`],
		)
		.concat(differences(ours.path, theirs.path));
	if (problems.length === 0) continue;
	failures++;
	console.log(`✗ ${name}, ${first.join(' ')}\n${problems.slice(0, 3).join('\n')}`);
}
rmSync(root, { recursive: true });
console.log(`${variants.length} upgrades, ${failures} differ`);
process.exitCode = failures ? 1 : 0;
