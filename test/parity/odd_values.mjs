// Every number that callers can pass, as NaN and other odd values, on both builds.
// The three known differences are SQLite's words for an OFFSET that is no whole number.
//   node test/parity/odd_values.mjs <candidate dist> <reference dist>
import { join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const NOW = 1_790_000_000_000;
Date.now = () => NOW;
const sides = [];
for (const dir of [candidate, reference])
	sides.push(await import(pathToFileURL(join(dir, 'index.js'))));
const odd = [NaN, Infinity, -Infinity, -0, 0, -1, 0.5, 1.5, 2 ** 53, null, '3'];
const make = (api) => {
	const db = new DatabaseSync(':memory:');
	api.initSoulsTables(db);
	const { write } = api;
	for (let i = 1; i <= 3; i++) {
		write.createSoul(db, { name: `S${i}`, essence: 'E', description: 'D', now: 1e12 });
		for (let k = 0; k < 4; k++)
			write.addTrait(db, i, { principle: `Holds ${k} of ${i}`, provenance: 'p', now: 1e12 });
	}
	for (let k = 0; k < 30; k++)
		write.dropShard(db, {
			content: `Mira reviews tea ${k % 4}`,
			source: ['a', 'b'][k % 2],
			soulIds: [1 + (k % 3)],
			tags: ['t'],
			now: 1e12 + k * 86400000,
		});
	for (let k = 0; k < 6; k++)
		write.recordTrace(db, {
			text: `Promise ${k}`,
			souls: [{ soulId: 1, role: 'owner' }],
			dueAt: 1e12 + k * 86400000,
			now: 1e12,
		});
	return db;
};
const ops = {
	getTraitLimit: (a, _d, n) => a.read.getTraitLimit({ traitLimit: n }),
	pending: (a, d, n) => a.read.pendingShardCount(d, n),
	getSoul: (a, d, n) => a.read.getSoul(d, n),
	profileNow: (a, d, n) => a.read.getSoulProfile(d, 1, { now: n }),
	limit: (a, d, n) => a.read.listShards(d, { limit: n }),
	offset: (a, d, n) => a.read.listShards(d, { offset: n }),
	page: (a, d, n) => a.read.searchShardsPage(d, 'tea', { limit: n, offset: n }),
	addTraitLimit: (a, d, n) =>
		a.write.addTrait(d, 1, { principle: 'New one', provenance: 'p' }, { traitLimit: n }),
	addTraitNow: (a, d, n) =>
		a.write.addTrait(d, 1, { principle: 'New two', provenance: 'p', now: n }),
	dropNow: (a, d, n) => a.write.dropShard(d, { content: 'X', source: 's', soulIds: [1], now: n }),
	dropAt: (a, d, n) =>
		a.write.dropShard(d, { content: 'X', source: 's', soulIds: [1], occurredAt: n }),
	fade: (a, d, n) => a.write.fadeExhaustedShards(d, { now: n }),
	weight: (a, d, n) =>
		a.write.recordTrace(d, { text: 'W', souls: [{ soulId: 1, role: 'owner' }], weight: n }),
	due: (a, d, n) =>
		a.write.recordTrace(d, { text: 'W', souls: [{ soulId: 1, role: 'owner' }], dueAt: n }),
	revise: (a, d, n) => a.write.reviseTrace(d, 1, { weight: n }),
	traceLimit: (a, d, n) => a.read.listTraces(d, { limit: n }),
	traceOffset: (a, d, n) => a.read.listTraces(d, { offset: n, limit: 3 }),
	dueDays: (a, d, n) => a.read.dueTraces(d, { withinDays: n }),
	dueNow: (a, d, n) => a.read.dueTraces(d, { now: n }),
	stats: (a, d, n) => a.read.traceStats(d, { halfLifeDays: n }),
	changed: (a, d, n) => a.read.changedSince(d, n),
	publication: (a, d, n) => a.read.renderPublication(d, 1, { maxBytes: n }),
	publicationBudget: (a, d, n) => a.read.renderPublication(d, 1, { budget: n }),
};
for (const key of [
	'minClusterSize',
	'similarityThreshold',
	'threshold',
	'minAge',
	'minAgeDays',
	'minSources',
	'minShards',
	'staleDays',
	'now',
	'pendingThreshold',
	'spreadDays',
	'minSpreadDays',
	'limit',
]) {
	ops[`readiness.${key}`] = (a, d, n) => a.read.crystallizationReadiness(d, { [key]: n });
	ops[`evidence.${key}`] = (a, d, n) => a.read.formatEvidence(d, 1, { [key]: n });
}
let count = 0,
	bad = 0;
const dump = (d) =>
	['souls', 'soul_traits', 'soul_shards', 'soul_traces'].map((t) =>
		d.prepare(`SELECT * FROM ${t}`).all(),
	);
for (const [name, op] of Object.entries(ops))
	for (const n of odd) {
		count++;
		const [x, y] = sides.map((a) => {
			const d = make(a);
			let r;
			try {
				r = { ok: op(a, d, n) };
			} catch (e) {
				r = { name: e.name, message: e.message };
			}
			return { r, rows: dump(d) };
		});
		if (!isDeepStrictEqual(x, y)) {
			bad++;
			if (bad < 25)
				console.log(
					name,
					n,
					'\n  npm',
					JSON.stringify(x.r).slice(0, 170),
					'\n  ref',
					JSON.stringify(y.r).slice(0, 170),
				);
		}
	}
console.log(count, 'calls,', bad, 'differ');
