import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
	chmodSync,
	copyFileSync,
	existsSync,
	mkdtempSync,
	readdirSync,
	readFileSync,
	rmSync,
	statSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { Readable, Writable } from 'node:stream';
import { type TestContext, test } from 'node:test';
import { createSoulsMcpServer } from '../mcp.ts';
import { runToolCli } from '../surfaces/cli.ts';
import { openSoulsDb } from './open_souls_db.ts';
import { soulsCliOptions } from './souls_cli_options.ts';

function fixture(t: TestContext) {
	const dir = mkdtempSync(join(tmpdir(), 'souls-read-'));
	t.after(() => rmSync(dir, { recursive: true, force: true }));
	return dir;
}

function legacy(dir: string) {
	const src = join(dir, 'old.db');
	const path = join(dir, 'copy.db');
	const db = new DatabaseSync(src);
	db.exec(`CREATE TABLE souls (id INTEGER PRIMARY KEY,name TEXT,slug TEXT,essence TEXT,description TEXT,level INTEGER,created_at INTEGER,updated_at INTEGER,deleted_at INTEGER,last_attuned_at INTEGER);
 INSERT INTO souls VALUES(1,'Reader',NULL,'Read carefully','review',1,1,1,NULL,NULL);
 CREATE TABLE soul_shards (id INTEGER PRIMARY KEY,content TEXT,source TEXT,status TEXT,sealed INTEGER,created_at INTEGER,updated_at INTEGER);
 INSERT INTO soul_shards VALUES(1,'evidence','test','pending',0,1,1);
 CREATE TABLE shard_souls(shard_id INTEGER,soul_id INTEGER);
 INSERT INTO shard_souls VALUES(1,1);`);
	db.close();
	copyFileSync(src, path);
	return path;
}

async function cli(path: string, ...args: string[]) {
	let out = '',
		err = '';
	const code = await runToolCli(['--db', path, ...args], {
		...soulsCliOptions,
		stdin: Readable.from([]),
		stdout: new Writable({
			write(chunk, _encoding, done) {
				out += chunk;
				done();
			},
		}),
		stderr: new Writable({
			write(chunk, _encoding, done) {
				err += chunk;
				done();
			},
		}),
	});
	return { code, out, err };
}

function client(dbPath: string, readOnly = false) {
	const server = createSoulsMcpServer({ dbPath, readOnly });
	return async (name: string, input: object = {}) => {
		const response = await server.handleMessage({
			jsonrpc: '2.0',
			id: 1,
			method: 'tools/call',
			params: {
				name,
				arguments: input,
				_meta: {
					'io.modelcontextprotocol/protocolVersion': '2026-07-28',
					'io.modelcontextprotocol/clientCapabilities': {},
				},
			},
		});
		return (response as { result: { isError: boolean; content: { text: string }[] } }).result;
	};
}

test('missing reads exit 3 and forced writes fail before creating parents', async (t) => {
	const dir = fixture(t),
		path = join(dir, 'missing', 'souls.db');
	for (const args of [
		['search', 'x'],
		['soul', 'show', '1'],
		['trace', 'list'],
		['config', 'list'],
		['call', 'search_souls', '{}'],
		['review_traces', '--view', 'list'],
	]) {
		const result = await cli(path, ...args);
		assert.equal(result.code, 3, result.err);
		assert.match(result.err, /Database not found.*migrate/);
	}
	for (const args of [
		['migrate'],
		['review', 'list'],
		['review', '1', '--no-change'],
		['config', 'set', 'strict', 'true'],
		['render', '1', '--into', join(dir, 'prompt')],
		['call', 'review_souls', '{"view":"list"}'],
		['trace', 'record', 'text'],
	]) {
		const result = await cli(path, ...args, '--read-only');
		assert.equal(result.code, 2, result.err);
		assert.match(result.err, /--read-only/);
	}
	assert.equal((await cli(path, 'migrate', '--help')).code, 0);
	assert.match((await cli(path, 'help', 'migrate')).out, /Create or upgrade/);
	assert.equal((await cli(path, 'migrate', 'extra')).code, 2);
	assert.equal((await client(path)('search_souls')).isError, true);
	assert.deepEqual(readdirSync(dir), []);
});

test('legacy reads project missing fields and tables without touching a chmod 400 copy', async (t) => {
	const dir = fixture(t),
		path = legacy(dir);
	const original = statSync(path, { bigint: true });
	assert.equal((await cli(path, 'trace', 'list')).code, 0);
	assert.equal(statSync(path, { bigint: true }).mtimeNs, original.mtimeNs);
	chmodSync(path, 0o400);
	const before = statSync(path, { bigint: true });
	for (const args of [
		['search'],
		['search', 'x'],
		['soul', 'show', 'Reader', '--history', '--include-evidence'],
		['trace', 'list'],
		['trace', 'stats'],
		['--read-only', 'config', 'list'],
		['render', '1'],
	]) {
		const result = await cli(path, ...args);
		assert.equal(result.code, 0, result.err);
		if (args.length === 1) assert.equal(JSON.parse(result.out).data.shards[0].content, 'evidence');
		if (args[0] === 'soul') assert.equal(JSON.parse(result.out).data.profile.pendingShardCount, 1);
	}
	const call = client(path);
	for (const [name, input] of [
		['inspect_souls_item', { soulId: 1 }],
		['review_traces', { view: 'list' }],
		['search_souls', {}],
	] as const) {
		const result = await call(name, input);
		assert.equal(result.isError, false, JSON.stringify(result));
	}
	assert.deepEqual(readFileSync(path), readFileSync(join(dir, 'old.db')));
	assert.equal(statSync(path, { bigint: true }).mtimeNs, before.mtimeNs);
	assert.deepEqual(readdirSync(dir).sort(), ['copy.db', 'old.db']);
});

test('explicit migration and review writes both upgrade old files, migrate is idempotent', async (t) => {
	for (const args of [
		['migrate', '--json'],
		['review', '1', '--no-change'],
		['review', 'list'],
	]) {
		const path = legacy(fixture(t));
		const result = await cli(path, ...args);
		assert.equal(result.code, 0, result.err);
		const check = new DatabaseSync(path, { readOnly: true });
		assert.ok(check.prepare('SELECT external_id,withdrawn_at FROM souls,soul_shards').get());
		assert.equal(
			check.prepare('SELECT count(*) n FROM soul_reviews').get()?.n,
			args.includes('--no-change') ? 1 : 0,
		);
		check.close();
		const bytes = readFileSync(path);
		assert.equal((await cli(path, 'migrate')).code, 0);
		assert.deepEqual(readFileSync(path), bytes);
	}
});

test('owned MCP chooses per call, sees live WAL writes, and honors readOnly', async (t) => {
	const dir = fixture(t),
		path = join(dir, 'souls.db');
	const call = client(path),
		locked = client(path, true);
	const add = {
		action: 'create',
		name: 'Reader',
		essence: 'Read carefully',
		description: 'Reviewer',
	};
	assert.equal((await call('search_souls')).isError, true);
	assert.match(JSON.stringify(await locked('manage_soul', add)), /--read-only/);
	assert.equal(existsSync(path), false);
	assert.equal((await call('manage_soul', add)).isError, false);
	const writer = await openSoulsDb(path);
	try {
		writer.exec("UPDATE souls SET essence='Live changes'");
		assert.match(JSON.stringify(await locked('inspect_souls_item', { soulId: 1 })), /Live changes/);
	} finally {
		writer.close();
	}
	chmodSync(path, 0o400);
	const reader = await openSoulsDb(path, { readOnly: true });
	try {
		assert.equal(reader.prepare('PRAGMA query_only').get()?.query_only, 1);
		assert.throws(() => reader.exec('DELETE FROM souls'), /readonly/);
	} finally {
		reader.close();
	}
	assert.equal((await call('inspect_souls_item', { soulId: 1 })).isError, false);
	assert.deepEqual(readdirSync(dir), ['souls.db']);
});

test('CLI process and both stdio entry points enforce read-only access', async (t) => {
	const dir = fixture(t),
		path = join(dir, 'nested', 'souls.db');
	const run = (args: string[], input = '') =>
		spawnSync(process.execPath, [...args, '--db', path], { encoding: 'utf8', input });
	const missing = run(['src/cli.ts', 'trace', 'list']);
	assert.equal(missing.status, 3, missing.stderr);
	assert.match(missing.stderr, /Database not found/);
	assert.deepEqual(readdirSync(dir), []);
	assert.equal((await cli(path, 'migrate')).code, 0);
	const input = [
		{ method: 'initialize' },
		{ method: 'tools/call', params: { name: 'search_souls', arguments: {} } },
		{ method: 'tools/call', params: { name: 'review_souls', arguments: { view: 'list' } } },
	]
		.map((req, id) => JSON.stringify({ jsonrpc: '2.0', id, ...req }))
		.join('\n');
	for (const args of [['src/cli.ts', 'mcp'], ['src/mcp_server_bin.ts']]) {
		const result = run([...args, '--read-only'], input);
		assert.equal(result.status, 0, result.stderr);
		const [, read, write] = result.stdout
			.trim()
			.split('\n')
			.map((line) => JSON.parse(line).result);
		assert.equal(read.isError, false);
		assert.equal(write.isError, true);
		assert.match(write.content[0].text, /--read-only/);
	}
});
