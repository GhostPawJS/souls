import { isDeepStrictEqual } from 'node:util';

type Loose = Record<string, never>;

// Rows straight from SQLite have no prototype; whether one has is not part of any promise.
const plain = (value: unknown): unknown => {
	if (Array.isArray(value)) return value.map(plain);
	const prototype = Object.getPrototypeOf(value ?? 0);
	if (prototype === null) return { ...(value as object) };
	if (prototype !== Object.prototype) return value;
	return Object.fromEntries(
		Object.entries(value as object).map(([key, part]) => [key, plain(part)]),
	);
};

/** Calls a function of the package by its name, and gives the result or everything about the error. */
export function call(api: unknown, db: unknown, group: string, name: string, args: unknown[]) {
	const { read, isSoulsError, ...groups } = api as Record<string, Loose> & {
		read: Record<string, (...args: unknown[]) => unknown>;
		isSoulsError: (error: unknown) => boolean;
	};
	try {
		const copies = args.map((arg) => structuredClone(arg));
		// Some functions have nothing to do with a database.
		const isPure = ['other', 'helpers', 'ether'].includes(group);
		const home = { read, other: read, helpers: groups.tools }[group] ?? groups[group];
		const run = (home as Record<string, unknown>)[name] as (...args: unknown[]) => {
			warnings?: unknown;
		};
		const value = isPure ? run(...copies) : run(db, ...copies);
		return { value: plain(value), warnings: value?.warnings };
	} catch (thrown) {
		const error = thrown as { name?: string; code?: string; exitCode?: number } | undefined;
		return {
			error: String(error),
			name: error?.name,
			code: error?.code,
			exit: error?.exitCode,
			domain: isSoulsError(error),
			known: error instanceof Error,
		};
	}
}

/** Equal down to the order of the fields. */
export const isSame = (a: unknown, b: unknown) =>
	isDeepStrictEqual(a, b) && JSON.stringify(a) === JSON.stringify(b);
