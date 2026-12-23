// Windows as far as a command line of the npm package sees it, for `node --import`: paths with
// backslashes, and a drive C that is the folder WINDOWS_DRIVE. A path that is not on the drive is an
// error. Serves the present build, which asks the process for modules, and 0.6.3, which imports them.

import fs from 'node:fs';
import { registerHooks } from 'node:module';
import { win32 } from 'node:path';
import sqlite from 'node:sqlite';
import url from 'node:url';

const drive = fs.realpathSync(process.env.WINDOWS_DRIVE ?? '');
const home = 'C:\\Users\\me';
const work = 'C:\\work';
const path = { ...win32, resolve: (...parts) => win32.resolve(work, ...parts) };

const outward = (given) => {
	const full = path.resolve(given);
	if (!/^C:\\/i.test(full))
		throw Object.assign(new Error(`${given}: no such drive`), { code: 'ENOENT' });
	return drive + full.slice(2).replaceAll('\\', '/');
};
const call = (name) => {
	return (given, ...rest) => {
		if (typeof given === 'number') return fs[name](given, ...rest);
		if (name === 'renameSync') rest[0] = outward(rest[0]);
		try {
			return fs[name](outward(given), ...rest);
		} catch (error) {
			error.message = error.message.replaceAll(outward(given), given);
			throw error;
		}
	};
};
const files = { ...fs };
for (const name of ['readFileSync', 'writeFileSync', 'mkdirSync', 'statSync', 'existsSync'])
	files[name] = call(name);
for (const name of ['renameSync', 'rmSync', 'unlinkSync']) files[name] = call(name);

const modules = {
	'node:fs': files,
	'node:path': path,
	'node:os': { homedir: () => home },
	'node:url': { ...url, fileURLToPath: (given) => url.fileURLToPath(given, { windows: true }) },
	'node:sqlite': {
		...sqlite,
		DatabaseSync: class extends sqlite.DatabaseSync {
			constructor(given, ...rest) {
				super(given === ':memory:' ? given : outward(given), ...rest);
			}
		},
	},
};
globalThis.windowsModules = modules;
for (const folder of [work, home]) fs.mkdirSync(outward(folder), { recursive: true });

Object.defineProperty(process, 'platform', { value: 'win32' });
const { getBuiltinModule } = process;
process.getBuiltinModule = (name) => modules[name] ?? getBuiltinModule(name);
registerHooks({
	resolve: (name, context, next) =>
		modules[name] && context.parentURL?.includes('/dist/')
			? { url: `windows:${name}`, shortCircuit: true }
			: next(name, context),
	load: (address, context, next) => {
		if (!address.startsWith('windows:')) return next(address, context);
		const name = address.slice('windows:'.length);
		const names = Object.keys(modules[name]).filter((key) => key !== 'default');
		const source = `const all = globalThis.windowsModules['${name}'];
export default all;
${names.map((key) => `export const ${key} = all.${key};`).join('\n')}`;
		return { format: 'module', source, shortCircuit: true };
	},
});
