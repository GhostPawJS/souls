import { existsSync, mkdirSync, realpathSync, statSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import type { SoulsDb, SoulsStatement } from '../database.ts';
import { SoulsNotFoundError } from '../errors.ts';
import { initSoulsTables } from '../init_souls_tables.ts';
import { CliUsageError } from '../surfaces/cli_args.ts';

export async function openSoulsDb(
	path: string,
	{ readOnly = false }: { readOnly?: boolean } = {},
): Promise<SoulsDb> {
	const now = () => performance.now();
	const started = now();
	if (path.startsWith('file:')) path = fileURLToPath(path);
	const timeout = Number(process.env.GHOSTPAW_SOULS_BUSY_TIMEOUT ?? 5000);
	if (!Number.isSafeInteger(timeout) || timeout < 0)
		throw new CliUsageError('busy-timeout must be a non-negative integer in milliseconds');
	const timing = (name: string, start = started) => {
		if (process.env.GHOSTPAW_SOULS_TIMINGS === '1')
			process.stderr.write(`timings ${name}=${(now() - start).toFixed(1)}ms\n`);
	};
	const original = process.emitWarning;
	process.emitWarning = ((warning, ...args: unknown[]) => {
		if (String(warning).startsWith('SQLite is an experimental feature')) return;
		Reflect.apply(original, process, [warning, ...args]);
	}) as typeof process.emitWarning;
	let sqlite: typeof import('node:sqlite');
	try {
		sqlite = process.getBuiltinModule('node:sqlite') as typeof sqlite;
	} finally {
		process.emitWarning = original;
	}
	if (!readOnly && path !== ':memory:') {
		const directory = dirname(path);
		try {
			mkdirSync(directory, { recursive: true });
		} catch (error) {
			const code = (error as NodeJS.ErrnoException).code;
			const reason =
				code === 'ENOTDIR' || code === 'EEXIST'
					? 'a path component is not a directory'
					: code === 'EACCES' || code === 'EPERM'
						? 'permission denied'
						: code === 'EROFS'
							? 'read-only file system'
							: code;
			throw new CliUsageError(`Cannot create database directory ${directory}: ${reason}`);
		}
	}
	const raw =
		readOnly && path !== ':memory:'
			? await openReader(sqlite, path)
			: new sqlite.DatabaseSync(path, { readOnly });
	const busyTimeout = `PRAGMA busy_timeout=${timeout}`;
	raw.exec(busyTimeout);
	const retry = <T>(operation: () => T): T => {
		const deadline = now() + timeout;
		let noticed = false;
		for (;;) {
			try {
				raw.exec('PRAGMA busy_timeout=0');
				return operation();
			} catch (error) {
				// The low byte of extended SQLite codes identifies BUSY (5) or LOCKED (6).
				if (![5, 6].includes((error as { errcode: number }).errcode & 255) || now() >= deadline)
					throw error;
				if (!noticed) {
					process.stderr.write(`Waiting for SQLite lock (timeout ${timeout}ms).\n`);
					noticed = true;
				}
				Atomics.wait(
					new Int32Array(new SharedArrayBuffer(4)),
					0,
					0,
					Math.min(25, Math.max(1, deadline - now())),
				);
			} finally {
				raw.exec(busyTimeout);
			}
		}
	};
	let projections = '';
	const db: SoulsDb = {
		exec: (sql) => retry(() => raw.exec(sql)),
		prepare: (sql) => {
			if (/^\s*SELECT/i.test(sql)) sql = projections + sql;
			if (/^\s*PRAGMA\s+busy_timeout\s*;?$/i.test(sql))
				return raw.prepare(sql) as unknown as SoulsStatement;
			const stmt = retry(() => raw.prepare(sql));
			const wrap =
				(method: 'run' | 'get' | 'all') =>
				(...params: unknown[]) =>
					retry(() => Reflect.apply(stmt[method], stmt, params));
			return { run: wrap('run'), get: wrap('get'), all: wrap('all') } as SoulsStatement;
		},
		close: () => {
			raw.close();
			timing('total');
		},
	};
	try {
		if (readOnly) {
			db.exec('PRAGMA query_only=ON; BEGIN');
			projections = readProjections(db);
		} else if (!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='souls'").get())
			db.exec('PRAGMA journal_mode=WAL');
		timing('open');
		if (!readOnly) {
			const initStart = now();
			initSoulsTables(db);
			timing('init', initStart);
		}
		return db;
	} catch (error) {
		db.close();
		throw error;
	}
}

// A normal reader can create -wal and -shm even after checkpoint. Snapshot
// idle databases through an immutable handle, checking for concurrent changes.
// A live WAL needs normal SQLite locking to see committed frames.
async function openReader(sqlite: typeof import('node:sqlite'), path: string) {
	if (!existsSync(path))
		throw new SoulsNotFoundError(`Database not found: ${path}. Run ghostpaw-souls migrate.`);
	path = realpathSync(path);
	const stamp = () => {
		const { ino, ctimeNs } = statSync(path, { bigint: true });
		return [ino, ctimeNs].join();
	};
	const before = stamp();
	const wal = `${path}-wal`;
	const live = () => existsSync(wal) || existsSync(`${path}-journal`);
	if (live()) {
		if (existsSync(wal) && !existsSync(`${path}-shm`)) throw new Error('Missing WAL index.');
		return new sqlite.DatabaseSync(path, { readOnly: true });
	}
	const source = new sqlite.DatabaseSync(`${pathToFileURL(path).href}?immutable=1`, {
		readOnly: true,
	});
	try {
		const uri = `file:${crypto.randomUUID()}?mode=memory&cache=shared`;
		const db = new sqlite.DatabaseSync(uri);
		try {
			await sqlite.backup(source, uri);
			if (before !== stamp() || live()) throw new Error('Database changed. Retry.');
			return db;
		} catch (error) {
			db.close();
			throw error;
		}
	} finally {
		source.close();
	}
}

// Shadow only incomplete tables with SELECT-only common table expressions.
// Qualifying the source with main keeps existing rows visible without any DDL.
function readProjections(db: SoulsDb) {
	const views = [];
	for (const [table, fields] of Object.entries({
		souls:
			'id name slug essence description level created_at updated_at deleted_at last_attuned_at external_id',
		soul_shards:
			'id content source status sealed created_at updated_at withdrawn_at withdrawal_reason superseded_by occurred_at inserted_at idempotency_key ref',
		shard_citations: 'shard_id trait_id created_at',
		shard_tags: 'shard_id tag',
		shard_souls: 'shard_id soul_id',
		soul_traits:
			'id soul_id status created_at updated_at principle provenance generation merged_into',
		souls_settings: 'key value',
		soul_reviews: 'id soul_id reason created_at',
		soul_revisions: 'id soul_id entity entity_id created_at old_text new_text reason operator',
		soul_revision_shards: 'revision_id shard_id',
		shard_fts: 'rowid shard_fts',
	})) {
		const columns = db.prepare(`PRAGMA table_info(${table})`).all<{ name: string }>();
		if (table === 'shard_fts' && columns.length) continue;
		const missing = fields
			.split(' ')
			.filter((name) => !columns.some((c) => c.name === name))
			.map((name) => `NULL AS ${name}`);
		if (missing.length)
			views.push(
				`${table} AS (SELECT ${missing}${columns.length ? `,* FROM main.${table}` : ' WHERE 0'})`,
			);
	}
	return views.length ? `WITH ${views} ` : '';
}
