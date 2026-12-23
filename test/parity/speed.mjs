// Times the hot paths of an npm build and a reference build side by side, call by call in turns, so
// that both see the same machine. CPU time leaves out what other programs take.
//   node test/parity/speed.mjs <candidate dist> <reference dist> [shards] [rounds] [name filter]
import { copyFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { performance } from 'node:perf_hooks';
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

async function open(directory, path) {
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
		'searchTraces, first page': () => read.searchTraces(db, 'solar', { limit: 20 }),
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
		reviseTrace: (i) => write.reviseTrace(db, 11, { text: `Revised ${i}` }),
		fadeExhaustedShards: () => write.fadeExhaustedShards(db),
		'dropShards, 500': (i) =>
			write.dropShards(
				db,
				Array.from({ length: 500 }, (_, k) => ({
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

const median = (samples) => samples.sort((a, b) => a - b)[samples.length >> 1];
const round = (value) => Number(value.toPrecision(3));
// Row by row, so that a run that is cut off has not been for nothing.
const print = (name, cells) =>
	console.log(name.padEnd(28) + cells.map((cell) => String(cell).padStart(12)).join(''));
try {
	const [ours, theirs] = ['npm', 'reference'].map((name) => join(folder, `${name}.db`));
	await seed(ours);
	copyFileSync(ours, theirs);
	const sides = [await open(candidate, ours), await open(reference, theirs)];
	print('CPU ms', ['reference', 'npm', 'npm saves', 'npm ×', 'wall ref / npm', 'samples']);
	for (const name of sides[0].names.filter((name) => name.includes(filter))) {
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
		const [b, c] = samples.map(({ cpu }) => median(cpu));
		const [wallB, wallC] = samples.map(({ wall }) => median(wall));
		print(name, [
			round(c),
			round(b),
			`${(100 * (1 - b / c)).toFixed(1)}%`,
			round(c / b),
			`${round(wallC)} / ${round(wallB)}`,
			samples[0].cpu.length,
		]);
	}
	for (const side of sides) side.close();
} finally {
	rmSync(folder, { recursive: true, force: true });
}
