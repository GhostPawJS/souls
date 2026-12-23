interface SoulsRunResult {
	lastInsertRowid: number | bigint;
	changes?: number | bigint | undefined;
}
interface SoulsStatement {
	run(...params: unknown[]): SoulsRunResult;
	get<TRecord = Record<string, unknown>>(...params: unknown[]): TRecord | undefined;
	all<TRecord = Record<string, unknown>>(...params: unknown[]): TRecord[];
}
/**
 * SQLite dependency injected into every souls operation.
 * Node.js `DatabaseSync` satisfies this interface directly.
 */
type SoulsDb = {
	exec(sql: string): void;
	prepare(sql: string): SoulsStatement;
	close(): void;
};

export type { SoulsDb, SoulsRunResult, SoulsStatement };
