import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { isNative, runCli } from '../support/cli.ts';

// There are native programs for the other systems only.
const skip = isNative || process.platform === 'win32';

test('files and databases are found by Windows paths', { skip }, async () => {
	const drive = mkdtempSync(join(tmpdir(), 'souls-windows-'));
	const preload = new URL('../support/windows.mjs', import.meta.url).href;
	const env = { NODE_OPTIONS: `--no-warnings --import=${preload}`, WINDOWS_DRIVE: drive };
	const run = (...args: string[]) => runCli(args, { env });
	const file = (path: string) => readFileSync(join(drive, path), 'utf8');
	try {
		mkdirSync(join(drive, 'work/sub'), { recursive: true });
		writeFileSync(join(drive, 'work/essence.txt'), 'Line one\r\nline two\r\n');
		const old = 'Mine\r\n<!-- souls:begin -->\r\nold\r\n<!-- souls:end -->\r\nmine too\r\n';
		writeFileSync(join(drive, 'work/AGENTS.md'), old);
		const essence = ['--essence', '@essence.txt', '--description', 'd'];
		assert.equal((await run('soul', 'create', 'Ada', ...essence)).code, 0);
		for (const path of ['AGENTS.md', 'sub\\new.md', '..\\work\\sub\\up.md', 'c:/work/mixed.md']) {
			const { code, err } = await run('render', 'Ada', '--into', path);
			assert.equal(code, 0, err);
			assert.match(err, /C:\\Users\\me\\\.ghostpaw\\souls\.db/);
		}
		assert.match(file('work/AGENTS.md'), /^Mine\r\n.*Line one.*mine too\r\n$/s);
		const written = readdirSync(join(drive, 'work'), { recursive: true }).sort();
		const names = ['AGENTS.md', 'essence.txt', 'mixed.md', 'sub', 'sub/new.md', 'sub/up.md'];
		assert.deepEqual(written, names);
		const db = new DatabaseSync(join(drive, 'Users/me/.ghostpaw/souls.db'));
		const paths = db.prepare('SELECT path FROM soul_publications ORDER BY id').all();
		db.close();
		assert.deepEqual(
			paths.map(({ path }) => path),
			['AGENTS.md', 'sub\\new.md', 'sub\\up.md', 'mixed.md'].map((path) =>
				path === 'mixed.md' ? 'c:\\work\\mixed.md' : `C:\\work\\${path}`,
			),
		);
		assert.equal((await run('diff', 'Ada', '--against', 'sub\\new.md')).code, 0);
		assert.equal((await run('--db', 'file:///C:/work/a%20b.db', 'soul', 'list')).code, 0);
		assert.ok(readdirSync(join(drive, 'work')).includes('a b.db'));
		const lost = await run('--db', 'D:\\x.db', 'soul', 'list');
		assert.match(lost.err, /Cannot create database directory D:\\: ENOENT/);
	} finally {
		rmSync(drive, { recursive: true });
	}
});
