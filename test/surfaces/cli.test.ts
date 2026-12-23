import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { runCli } from '../support/cli.ts';

const dir = mkdtempSync(join(tmpdir(), 'souls-cli-'));
after(() => rmSync(dir, { recursive: true, force: true }));
const path = join(dir, 'souls.db');
const invoke = (args: string[], input = '') =>
	runCli(args, { input, env: { GHOSTPAW_SOULS_DB: path } });
const soul = { action: 'create', name: 'Reviewer', essence: 'Read intent', description: 'Reviews' };

test('informational commands do not open a database', async () => {
	for (const args of [
		[],
		['--help'],
		['-h'],
		['help'],
		['--version'],
		['-v'],
		['tools'],
		['tools', '--json'],
		['describe', 'manage-soul'],
		['skill'],
	]) {
		const result = await invoke(args);
		assert.equal(result.code, 0);
		assert.ok(result.out);
	}
	assert.ok(!existsSync(path));
});

test('CLI coerces schema flags, aliases, arrays, objects and global options', async () => {
	const memory = ['--db', ':memory:'];
	assert.equal((await invoke(['call', 'manage_soul', JSON.stringify(soul)])).code, 0);
	const result = await invoke([
		'observe-soul',
		'--action',
		'drop',
		'--content',
		'Read it twice',
		'--source',
		'chat',
		'--sealed',
		'--soul-ids',
		'1',
		'--tags',
		'one',
		'--tags',
		'two',
		'--occurred-at',
		'1234',
		'--compact',
	]);
	assert.equal(result.code, 0, result.err);
	assert.equal(result.out.trim().split('\n').length, 1);
	const { shard } = JSON.parse(result.out).data;
	assert.deepEqual(
		[shard.sealed, shard.soulIds, shard.tags, shard.occurredAt],
		[true, [1], ['one', 'two'], 1234],
	);
	const plan =
		'{"newEssence":"New","consolidations":[],"promotedTraitIds":[],"carriedTraitIds":[]}';
	const validated = await invoke([
		'level_up_soul',
		'--action=validate',
		'--soul_id=1',
		'--plan',
		plan,
	]);
	assert.equal(validated.code, 0, validated.err);
	assert.equal(JSON.parse(validated.out).data.valid, true);
	const listed = await invoke(['review_souls', '--view', 'list', ...memory]);
	assert.deepEqual(JSON.parse(listed.out).data.souls ?? [], []);
	assert.equal((await invoke(['search_souls', '--query=Read', '--soul_ids', '[1,2]'])).code, 2);
});

test('CLI JSON args and stdin, errors, clarification and usage exit codes', async () => {
	const input = '{"view":"list"}';
	for (const args of [
		['call', 'review_souls', input],
		['call', 'review-souls', '-'],
		['call', 'review_souls'],
	])
		assert.equal((await invoke(args, input)).code, 0);
	assert.equal((await invoke(['call', 'inspect_souls_item', '{"soulId":99}'])).code, 1);
	const unclear = await invoke(['call', 'manage_soul', '{"action":"create"}']);
	assert.equal(unclear.code, 3);
	for (const value of ['[]', '{}', '{"view":1}', '{']) {
		const result = await invoke(['call', 'review_souls', value, '--db', join(dir, 'none.db')]);
		assert.equal(result.code, 1);
		assert.ok(result.err);
		assert.equal(result.out, '');
	}
	assert.ok(!existsSync(join(dir, 'none.db')));
	for (const args of [
		['unknown'],
		['--db'],
		['review_souls', '--bad', '1'],
		['review_souls', '--view'],
	])
		assert.equal((await invoke(args)).code, 2);
	const other = join(dir, 'mcp.db');
	const call = { name: 'review_souls', arguments: { view: 'list' } };
	const messages = [
		{ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} },
		{ jsonrpc: '2.0', id: 2, method: 'tools/call', params: call },
	];
	const served = await invoke(
		['mcp', '--db', other],
		messages.map((message) => `${JSON.stringify(message)}\n`).join(''),
	);
	assert.equal(served.code, 0, served.err);
	assert.ok(existsSync(other));
});

test('noun verb commands use schema parsing, help, JSON, quiet and stdin', async () => {
	const update = ['soul', 'update', '1', '--slug', 'mentor'];
	assert.equal((await invoke([...update, '--json'])).code, 0);
	const mixed = await invoke(
		['soul', 'update', '-', '--slug', 'mentor', '--json'],
		'{"soulId":1,"slug":"other","description":"New"}',
	);
	const changed = JSON.parse(mixed.out).data.soul;
	assert.deepEqual([changed.slug, changed.description], ['mentor', 'New']);
	assert.equal((await invoke([...update, '--quiet'])).out, '');
	assert.match((await invoke(['soul', 'update', '--help'])).out, /--slug/);
	assert.match((await invoke(['help', 'soul'])).out, /soul update/);
	for (const shell of ['bash', 'zsh', 'fish'])
		assert.match((await invoke(['completions', shell])).out, /soul/);
	assert.equal((await invoke(['soul', 'show', '1'])).code, 0);
	assert.equal((await invoke(['soul', 'show', '99'])).code, 3);
	const bad = await invoke(['search', 'Read', '--limit=bad', '--json']);
	assert.equal(bad.code, 2);
	assert.equal(JSON.parse(bad.out).error.code, 'usage_error');
	assert.equal((await invoke(['soul', 'show'], '{"soulId":1}')).code, 0);
	assert.equal((await invoke(['soul', 'update', '-'], '{bad')).code, 2);
});

test('failures inside a tool return 1, others 70, and both are explained', async () => {
	const broken = join(dir, 'broken.db');
	const { DatabaseSync } = await import('node:sqlite');
	assert.equal((await runCli(['soul', 'list', '--db', broken])).code, 0);
	const db = new DatabaseSync(broken);
	db.exec("CREATE TRIGGER no BEFORE INSERT ON souls BEGIN SELECT RAISE(ABORT, 'failure'); END");
	db.close();
	const create = ['soul', 'create', 'A', '--essence', 'E', '--description', 'D', '--db', broken];
	const result = await runCli(create);
	assert.equal(result.code, 1);
	assert.match(result.err, /failure/);
	const junk = join(dir, 'junk.db');
	writeFileSync(junk, 'not a database, though as long as the header of one would be '.repeat(3));
	const unreadable = await runCli(['soul', 'list', '--db', junk]);
	assert.equal(unreadable.code, 70);
	assert.match(unreadable.err, /file is not a database/);
});

test('noun verb error results preserve JSON and conflict exit codes', async () => {
	const create = ['soul', 'create', 'Reviewer', '--essence', 'E', '--description', 'D', '--json'];
	for (const [args, expected, message] of [
		[['soul', 'show', '99', '--json'], 3, /not found/],
		[create, 1, /already/],
	] as const) {
		const result = await invoke([...args]);
		assert.equal(result.code, expected, result.err);
		assert.equal(JSON.parse(result.out).ok, false);
		assert.match(result.err, message);
	}
	const bind = (id: string) =>
		invoke([
			'soul',
			'create',
			`Bound ${id}`,
			'--essence',
			'E',
			'--description',
			'D',
			'--external-id',
			'x',
		]);
	assert.equal((await bind('1')).code, 0);
	const conflict = await bind('2');
	assert.equal(conflict.code, 4);
	assert.match(conflict.err, /already bound/);
});
