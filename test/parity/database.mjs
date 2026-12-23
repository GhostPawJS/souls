// The whole content of a database, in an order that does not depend on how it was written.
import { DatabaseSync } from 'node:sqlite';

/** Schema and rows of an open database. Publications are named by random draft files only on disk,
 * so everything stored is comparable. */
export function rows(db) {
	const all = (sql) =>
		db
			.prepare(sql)
			.all()
			.map((row) => Object.values(row));
	const schema = all(
		"SELECT type, name, tbl_name, sql FROM sqlite_master WHERE name NOT LIKE '%_fts_%' ORDER BY name",
	);
	const tables = schema.filter(
		([type, name]) => type === 'table' && !name.endsWith('_fts') && name !== 'sqlite_sequence',
	);
	return {
		schema,
		...Object.fromEntries(
			tables.map(([, name]) => {
				const columns = db
					.prepare(`PRAGMA table_info(${name})`)
					.all()
					.map((column) => column.name);
				return [
					name,
					all(
						`SELECT *, ${columns.map((column) => `typeof("${column}")`).join(' || ')} FROM ${name} ORDER BY ${columns.map((_, index) => index + 1).join(', ')}`,
					),
				];
			}),
		),
		integrity: all('PRAGMA integrity_check'),
	};
}

export function dump(path) {
	const db = new DatabaseSync(path, { readOnly: true });
	try {
		return rows(db);
	} finally {
		db.close();
	}
}

/** Names of the parts that differ, each with its first difference. `neutral` removes from the JSON of
 * either side what is bound to differ. */
export function differences(left, right, neutral = (json) => json) {
	const [a, b] = [left, right].map((path, side) =>
		JSON.parse(neutral(JSON.stringify(dump(path)), side)),
	);
	return [...new Set([...Object.keys(a), ...Object.keys(b)])]
		.filter((part) => JSON.stringify(a[part]) !== JSON.stringify(b[part]))
		.map((part) => {
			const at = (a[part] ?? []).findIndex(
				(row, index) => JSON.stringify(row) !== JSON.stringify(b[part]?.[index]),
			);
			return `${part}[${at}] of ${a[part]?.length}/${b[part]?.length}:\n  new: ${JSON.stringify(a[part]?.[at])?.slice(0, 500)}\n  old: ${JSON.stringify(b[part]?.[at])?.slice(0, 500)}`;
		});
}
