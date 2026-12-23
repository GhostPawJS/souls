// Times the hot paths of the native program, an npm build and a reference build side by side, call by
// call in turns, so that all see the same machine. CPU time leaves out what other programs take.
//   node test/parity/speed.mjs <candidate dist> <reference dist> [shards] [rounds] [name filter]
// SEED=<file> keeps the database for the next run. SKIP=<regular expression> leaves out operations:
// in 0.6.3 a drop, readiness and maintenance take minutes with 10,000 shards.
import { spawn } from 'node:child_process';
import { copyFileSync, existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { performance } from 'node:perf_hooks';
import { createInterface } from 'node:readline';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { createServer, hotPaths } from '../../scripts/guard/config.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const [shards = '10000', rounds = '15', filter = ''] = process.argv.slice(4);
const size = Number(shards);
const souls = 20;
const day = 86_400_000;
const folder = mkdtempSync(join(tmpdir(), 'souls-speed-'));
const load = (directory, file) => import(pathToFileURL(join(directory, file)));

let state = 42;
const random = () => {
	state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
	return state / 4294967296;
};
const pick = (list) => list[Math.floor(random() * list.length)];
const people = ['Mira', 'Theo', 'Aya', 'Leon', 'Nora', 'Sam'];
const actions = ['reviews', 'documents', 'schedules', 'measures', 'rejects', 'explains'];
const topics = ['jasmine tea', 'database backups', 'release plans', 'code review', 'solar power'];
const text = (i) => `${pick(people)} ${pick(actions)} ${pick(topics)} for project ${i}`;

/** One database for all. The candidate writes the rows and the schema that the reference would, no
 *  index more, but the reference would take several minutes for it. */
async function seed(path) {
	const { initSoulsTables, write } = await load(candidate, 'index.js');
	const db = new DatabaseSync(path);
	db.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=OFF');
	initSoulsTables(db);
	const now = Date.now() - 90 * day;
	for (let i = 1; i <= souls; i++) {
		write.createSoul(db, { name: `Soul ${i}`, essence: `Reads ${i}`, description: 'D', now });
		for (let k = 0; k < 6; k++)
			write.addTrait(db, i, { principle: `${text(k)} with care`, provenance: 'seen', now });
	}
	for (let from = 0; from < size; from += 1000)
		write.dropShards(
			db,
			Array.from({ length: Math.min(1000, size - from) }, (_, k) => ({
				content: text(from + k),
				source: pick(['chat', 'review', 'manual']),
				soulIds: [1 + Math.floor(random() * souls)],
				tags: [pick(['work', 'home', 'code'])],
				now: now + Math.floor(random() * 80 * day),
			})),
		);
	for (let i = 0; i < size / 10; i++) {
		const trace = write.recordTrace(db, {
			text: `Promise: ${text(i)}`,
			souls: [{ soulId: 1 + (i % souls), role: 'owner' }],
			tags: [pick(['work', 'home'])],
			dueAt: now + Math.floor(random() * 120 * day),
			now,
		});
		if (i % 3 === 0)
			write.settleTrace(db, trace.id, { as: 'done', reason: 'kept', now: now + day });
	}
	db.close();
}

async function node(directory, path) {
	const [api, mcp] = [await load(directory, 'index.js'), await load(directory, 'mcp.js')];
	const { read, write } = api;
	const db = new DatabaseSync(path);
	const other = new DatabaseSync(path);
	for (const connection of [db, other]) connection.exec('PRAGMA synchronous=OFF');
	const middle = Math.floor(size / 2);
	const calls = (count, act) => () => {
		const fresh = new DatabaseSync(path);
		for (let i = 0; i < count; i++) act(fresh);
		fresh.close();
	};
	// The value has to change: SQLite does not write what is there already.
	const elsewhere = (act) => (i) => {
		other.prepare('UPDATE soul_shards SET content = ? WHERE id = 9').run(`Elsewhere ${i}`);
		act(db);
	};
	const search = (on) => read.searchShards(on, 'jasmine tea');
	const evidence = (on) => read.formatEvidence(on, 3);
	const operations = {
		...hotPaths(api, db, createServer(mcp, db)),
		'search, no match': () => read.searchShards(db, 'zebra quantum'),
		'search, first page': () => read.searchShardsPage(db, 'tea', { limit: 20 }),
		'listShards, first page': () => read.listShardsPage(db, { limit: 20 }),
		pendingShardCount: () => read.pendingShardCount(db, 3),
		shardCountsPerSoul: () => read.shardCountsPerSoul(db),
		shardCountsByTag: () => read.shardCountsByTag(db),
		listSouls: () => read.listSouls(db),
		getSoulProfile: () => read.getSoulProfile(db, 3),
		renderSoul: () => read.renderSoul(db, 3),
		formatEvidence: () => evidence(db),
		crystallizationReadiness: () => read.crystallizationReadiness(db),
		getTrace: () => read.getTrace(db, 7),
		'listTraces, first page': () => read.listTraces(db, { limit: 20 }),
		'searchTraces, first page': () => read.searchTraces(db, { query: 'solar', limit: 20 }),
		dueTraces: () => read.dueTraces(db),
		traceStats: () => read.traceStats(db),
		'new connection, 1 search': calls(1, search),
		'new connection, 2 searches': calls(2, search),
		'new connection, 5 searches': calls(5, search),
		'new connection, 1 evidence': calls(1, evidence),
		'new connection, 2 evidence': calls(2, evidence),
		'foreign write, 1 search': elsewhere(search),
		'foreign write, 1 evidence': elsewhere(evidence),
		revealShards: (i) => write.revealShards(db, [middle + i]),
		addTrait: (i) => {
			const trait = write.addTrait(db, 5, { principle: `Holds ${i} apart`, provenance: 'seen' });
			write.revertTrait(db, trait.id);
		},
		citeShard: (i) => write.citeShard(db, 100 + i, 1),
		recordTrace: (i) =>
			write.recordTrace(db, { text: `Call ${i}`, souls: [{ soulId: 2, role: 'owner' }] }),
		'recordTraceBatch, 200': (i) =>
			write.recordTraceBatch(
				db,
				Array.from({ length: 200 }, (_, k) => ({
					text: `Batch ${i} item ${k}`,
					souls: [{ soulId: 2, role: 'owner' }],
				})),
			),
		reviseTrace: (i) => write.reviseTrace(db, 11, { text: `Revised ${i}`, reason: 'moved' }),
		fadeExhaustedShards: () => write.fadeExhaustedShards(db),
		'dropShards, 100': (i) =>
			write.dropShards(
				db,
				Array.from({ length: 100 }, (_, k) => ({
					content: `Batch ${i} holds item ${k} for Aya`,
					source: 'chat',
					soulIds: [4],
				})),
			),
		initSoulsTables: () => api.initSoulsTables(db),
	};
	return {
		names: Object.keys(operations),
		async time(name, i) {
			const [before, start] = [process.cpuUsage(), performance.now()];
			await operations[name](i);
			const used = process.cpuUsage(before);
			return [(used.user + used.system) / 1000, performance.now() - start];
		},
		close: () => {
			other.close();
			db.close();
		},
	};
}

function native(path) {
	const program = new URL('../../_build/default/test/speed.exe', import.meta.url).pathname;
	const child = spawn(program, [path], { stdio: ['pipe', 'pipe', 'inherit'] });
	const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
	return {
		async time(name, i) {
			child.stdin.write(`${name} ${i}\n`);
			const { value, done } = await lines.next();
			if (done) throw new Error(`native ${name} failed`);
			return value.split(' ').map(Number);
		},
		close: () => child.stdin.end(),
	};
}

const median = (samples) => samples.sort((a, b) => a - b)[samples.length >> 1];
const round = (value) => Number(value.toPrecision(3));
// Row by row, so that a run that is cut off has not been for nothing.
const print = (name, cells) =>
	console.log(name.padEnd(28) + cells.map((cell) => String(cell).padStart(12)).join(''));
try {
	const paths = ['native', 'npm', 'reference'].map((name) => join(folder, `${name}.db`));
	const { SEED, SKIP } = process.env;
	if (SEED && existsSync(SEED)) copyFileSync(SEED, paths[0]);
	else await seed(paths[0]);
	if (SEED && !existsSync(SEED)) copyFileSync(paths[0], SEED);
	for (const path of paths.slice(1)) copyFileSync(paths[0], path);
	const sides = [
		native(paths[0]),
		await node(candidate, paths[1]),
		await node(reference, paths[2]),
	];
	print('CPU ms', ['reference', 'npm', 'native', 'npm saves', 'native saves', 'npm ×', 'native ×']);
	for (const name of sides[1].names.filter(
		(name) => name.includes(filter) && !(SKIP && new RegExp(SKIP).test(name)),
	)) {
		const samples = sides.map(() => ({ cpu: [], wall: [] }));
		const start = performance.now();
		try {
			// The first calls warm up. What takes seconds is measured less often, and says so.
			for (let i = 0; i < Number(rounds) + 3; i++) {
				const isMeasured = samples.every(({ cpu }) => cpu.length > 0);
				if (isMeasured && performance.now() - start > 4000) break;
				for (let turn = 0; turn < sides.length; turn++) {
					const side = (i + turn) % sides.length;
					const [cpu, wall] = await sides[side].time(name, i);
					if (i < 3 && performance.now() - start < 2000) continue;
					samples[side].cpu.push(cpu);
					samples[side].wall.push(wall);
				}
			}
		} catch (error) {
			print(name, [String(error).slice(0, 80)]);
			continue;
		}
		const [a, b, c] = samples.map(({ cpu }) => median(cpu));
		const saved = (time) => `${(100 * (1 - time / c)).toFixed(1)}%`;
		print(name, [
			...[c, b, a].map(round),
			saved(b),
			saved(a),
			round(c / b),
			round(c / a),
			`(${samples[0].cpu.length} samples)`,
		]);
	}
	for (const side of sides) side.close();
} finally {
	rmSync(folder, { recursive: true, force: true });
}
