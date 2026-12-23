import { equal } from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { it } from 'node:test';

it('the library loads and works where there is no process, as in browsers', () => {
	const script = `
		import { DatabaseSync } from 'node:sqlite';
		const { stdout } = process;
		delete globalThis.process;
		const { initSoulsTables, read, write } = await import('@ghostpaw/souls');
		const db = new DatabaseSync(':memory:');
		initSoulsTables(db);
		const soul = write.createSoul(db, { name: 'Fox', essence: 'E', description: 'D' });
		write.dropShard(db, { content: 'Seen', source: 'test', soulIds: [soul.id] });
		stdout.write(read.getSoulProfile(db, soul.id).soul.name);
	`;
	const { stdout, stderr } = spawnSync(
		process.execPath,
		['--no-warnings', '--input-type=module', '--eval', script],
		{ encoding: 'utf8' },
	);
	equal(stdout, 'Fox', stderr);
});
