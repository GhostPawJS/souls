import { mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { initSoulsTables, type SoulsDb } from '@ghostpaw/souls';

/** An empty in-memory database. */
export async function openTestDatabase(): Promise<SoulsDb> {
	return new DatabaseSync(':memory:');
}

/** An in-memory database with the tables of souls. */
export async function createInitializedSoulsDb(): Promise<SoulsDb> {
	const db = await openTestDatabase();
	initSoulsTables(db);
	return db;
}

/** A database that knows where its file is. */
export type SharedSoulsDb = SoulsDb & Pick<DatabaseSync, 'location'>;

/** The same in a file, so that the command line can share it; it is the default one of a home. */
export async function createSharedSoulsDb(): Promise<SharedSoulsDb> {
	const folder = mkdtempSync(join(tmpdir(), 'souls-test-'));
	process.once('exit', () => rmSync(folder, { recursive: true, force: true }));
	mkdirSync(join(folder, '.ghostpaw'));
	const db = new DatabaseSync(join(folder, '.ghostpaw', 'souls.db'));
	db.exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = OFF');
	initSoulsTables(db);
	return db;
}
