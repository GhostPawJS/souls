// Compares the prompt catalogue of two npm builds: files that a local server hands out in every
// way it can, and random files, searches and changes.
//   node test/parity/ether.mjs <candidate dist> <reference dist> [seed] [rounds]
import { createServer } from 'node:http';
import { resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

const [candidate, reference, seed = '1', rounds = '4000'] = process.argv.slice(2);
const load = async (directory) =>
	(await import(pathToFileURL(resolve(directory, 'index.js')))).ether;
const sides = [await load(candidate), await load(reference)];
let clock = 1_760_000_000_000;
Date.now = () => clock;

let state = Number(seed) * 7919 + 1;
const random = () => {
	state = (state * 48271) % 2147483647;
	return state / 2147483647;
};
const pick = (list) => list[Math.floor(random() * list.length)];
const some = (most, make) => Array.from({ length: Math.floor(random() * (most + 1)) }, make);

let failures = 0;
let total = 0;
async function outcome(run) {
	try {
		return { value: await run() };
	} catch (error) {
		return { error: error?.constructor?.name, name: error?.name, message: error?.message };
	}
}
async function compare(what, run) {
	total++;
	const [a, b] = [await outcome(() => run(sides[0], 0)), await outcome(() => run(sides[1], 1))];
	if (isDeepStrictEqual(a, b)) return a;
	// What TypeScript rules out may fail with other words.
	if (a.error === 'TypeError' && b.error === 'TypeError') return a;
	if (++failures <= 10)
		console.log(`✗ ${what}\n  new: ${JSON.stringify(a)}\n  old: ${JSON.stringify(b)}`);
	return a;
}

const cells = [
	'act',
	'prompt',
	'type',
	'contributor',
	' act ',
	'Linux Terminal',
	'É!x',
	'a',
	' ',
	'',
];
const csv = () =>
	random() < 0.5
		? some(14, () => pick([...cells, '"', '""', ',', ',', '\n', '\r\n', '\r', '😀', '"a,b"'])).join(
				'',
			)
		: [
				pick([
					'act,prompt',
					'"act","prompt","type"',
					'act,prompt,type,contributor',
					'prompt,act,act',
				]),
				...some(4, () =>
					some(5, () => pick([...cells, `"${pick(cells)}""x"`, '"two\nlines"', '" sp "'])).join(
						',',
					),
				),
			].join(pick(['\n', '\r\n', '\r']));
const flags = () =>
	Object.fromEntries(
		some(3, () => [
			pick(['is_agent', 'image', '2', '1', 'creationDate']),
			pick([true, false, 1, null]),
		]),
	);
const prompt = () => ({
	agent_name: pick(['Writer', ' Code Reviewer ', '', undefined, null, 'É']),
	description: pick(['Writes', ' x ', undefined, null, '']),
	features: pick([undefined, null, flags(), flags()]),
	metadata: pick([undefined, null, {}, { original_filename: 'w.md' }, { original_filename: '' }]),
	full_data: pick([
		undefined,
		{ 'System Prompt': pick(['You write.', '  ', '', null, 5]) },
		{ 'System Prompt': 'Do it ', 'Creation Date': pick([null, '', '2024-01-01', 7]) },
	]),
});
const json = () =>
	pick([
		'',
		'{',
		'[]',
		'{"prompts":{}}',
		'{"prompts":[]}',
		JSON.stringify({ prompts: some(5, prompt) }),
		JSON.stringify({ prompts: some(5, prompt) }),
		JSON.stringify({ prompts: some(5, prompt) }),
	]);

for (let round = 0; round < Number(rounds); round++) {
	const [table, index] = [csv(), json()];
	await compare(`parseCsvSource ${JSON.stringify(table)}`, (ether) => ether.parseCsvSource(table));
	await compare(`parseJsonSource ${index}`, (ether) => ether.parseJsonSource(index));
}

const books = {
	csv: 'act,prompt,type,contributor\nLinux Terminal,"I want you to act as a terminal, please",TEXT,ann\nWriter,Write é well,,\nEmpty,,,\n',
	json: JSON.stringify({
		prompts: [
			{
				agent_name: 'Coach',
				description: 'Trains',
				features: { is_agent: true },
				full_data: { 'System Prompt': 'You are a coach.' },
			},
			{
				agent_name: 'Poet',
				full_data: { 'System Prompt': 'Rhyme.'.repeat(60), 'Creation Date': '2024' },
			},
		],
	}),
};
let requests = [];
const server = createServer(({ url, headers }, response) => {
	requests.push([url, headers['user-agent'], headers['if-none-match'], headers.accept]);
	const [, route, detail = ''] = url.split('/');
	const answer = (status, fields = {}, body = '') => response.writeHead(status, fields).end(body);
	if (route === 'csv') answer(200, { etag: '"one"' }, books.csv);
	else if (route === 'json') answer(200, {}, books.json);
	else if (route === 'twice') answer(200, {}, 'act,prompt\nA b,1\na-B,2\n');
	else if (route === 'cached')
		headers['if-none-match'] === '"c"'
			? answer(304, detail ? { etag: '"d"' } : {})
			: answer(200, { etag: '"c"' }, books.csv);
	else if (route === 'status') answer(Number(detail), {}, 'nothing');
	else if (route === 'hop')
		answer(Number(url.split('/')[3] ?? 302), {
			location: Number(detail) > 1 ? `/hop/${Number(detail) - 1}` : pick.target,
		});
	else if (route === 'absolute') answer(301, { location: `http://${headers.host}/csv` });
	else if (route === 'relative') answer(308, { location: '../csv' });
	else if (route === 'elsewhere') answer(302, { location: 'ftp://localhost/x' });
	else if (route === 'nowhere') answer(302, { location: 'http://[' });
	else if (route === 'cut') {
		response.writeHead(200, { 'content-length': '100' }).write('act,');
		setTimeout(() => response.destroy(), 20);
	} else if (route === 'stall') response.writeHead(200).write('act,');
	else if (route === 'slow') {
		response.writeHead(200, { etag: 'W/"s"' });
		const parts = Buffer.from(books.csv);
		let at = 0;
		const timer = setInterval(() => {
			response.write(parts.subarray(at, at + 11));
			at += 11;
			if (at >= parts.length) {
				clearInterval(timer);
				response.end();
			}
		}, 30);
	} else if (route === 'bytes')
		answer(200, {}, Buffer.from('act,prompt\n\ufeffa,\xff\xc3', 'latin1'));
	else if (route === 'broken') response.socket.destroy();
	else if (route !== 'silent') answer(404);
});
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const origin = `http://127.0.0.1:${server.address().port}`;
pick.target = '/csv';

/** As `compare`, and with the same requests. */
async function online(what, run) {
	const seen = [];
	await compare(what, async (ether, side) => {
		requests = [];
		const result = await run(ether, side).finally(() => seen.push(requests));
		return result && { ...result, durationMs: undefined };
	});
	if (!isDeepStrictEqual(seen[0], seen[1])) {
		failures++;
		console.log(
			`✗ requests of ${what}\n  new: ${JSON.stringify(seen[0])}\n  old: ${JSON.stringify(seen[1])}`,
		);
	}
}
const pages =
	'csv json twice cached cached/new status/204 status/301 status/400 status/500 hop/1 hop/5 hop/6 hop/9 hop/1/303 hop/1/307 absolute relative elsewhere nowhere cut bytes broken missing slow silent stall'.split(
		' ',
	);
for (const page of pages)
	for (const options of [undefined, { etag: '"c"' }, { etag: '', timeoutMs: 150 }]) {
		if (/silent|stall/.test(page) && !options?.timeoutMs) continue;
		await online(`fetchText ${page} ${JSON.stringify(options)}`, (ether) =>
			ether.fetchText(`${origin}/${page}`, options),
		);
	}
for (const url of ['http://127.0.0.1:1/', 'nonsense', 'https://127.0.0.1:1/'])
	await online(`fetchText ${url}`, (ether) => ether.fetchText(url));

const dbs = sides.map((ether) => {
	const db = new DatabaseSync(':memory:');
	ether.initEtherTables(db);
	ether.initEtherTables(db);
	return db;
});
const { default: lib } = {
	default: await Promise.all(
		[candidate, reference].map(
			(directory) => import(pathToFileURL(resolve(directory, 'index.js'))),
		),
	),
};
for (const [side, library] of lib.entries()) library.initSoulsTables(dbs[side]);
const both = (what, name, ...args) =>
	compare(`${name} ${what} ${JSON.stringify(args)}`, (ether, side) =>
		ether[name](dbs[side], ...args),
	);
const dump = () =>
	compare('database', (_, side) =>
		['sqlite_master', 'ether_sources', 'ether_entries', 'ether_fts_data', 'souls'].map((table) =>
			dbs[side]
				.prepare(`SELECT * FROM ${table}`)
				.all()
				.map((row) => ({ ...row, rootpage: 0 })),
		),
	);
await both('', 'registerDefaults');
for (const id of [...sides[0].ALL_KNOWN_SOURCES].map((source) => source.id))
	await both('', 'removeSource', id);
const kinds = { csv: 'github-csv', twice: 'github-csv', json: 'github-json' };
const queries = [
	'terminal',
	'write é',
	'a',
	'',
	' coach ',
	'"',
	'you AND',
	'100%',
	'name:poet',
	'日本',
];
for (let round = 0; round < Number(rounds); round++) {
	clock += Math.floor(random() * 1e6);
	const page = pick(['csv', 'json', 'twice', 'cached', 'status/500', 'cached/new']);
	const id = pick(['one', 'two', 'three', '', ' ']);
	const url = pick([`${origin}/${page}`, `${origin}/${page}`, `${origin}/${page}`, ' ']);
	const roll = random();
	if (roll < 0.15)
		await both('', 'register', {
			id,
			url,
			kind: kinds[page] ?? pick(['github-csv', 'other']),
			label: page,
		});
	else if (roll < 0.3)
		await online(`refreshSource ${id}`, (ether, side) => ether.refreshSource(dbs[side], id));
	else if (roll < 0.33)
		await online('refreshAll', async (ether, side) => {
			const { results, totalEntries } = await ether.refreshAll(dbs[side], { timeoutMs: 5000 });
			return { results: results.map((r) => ({ ...r, durationMs: 0 })), totalEntries };
		});
	else if (roll < 0.38) await both('', 'removeSource', id);
	else if (roll < 0.5) await both('', 'countEntries', pick([undefined, id, null]));
	else if (roll < 0.6) await both('', pick(['listSources', 'getSource']), id);
	else if (roll < 0.85)
		await both(
			'',
			'search',
			pick(queries),
			pick([
				undefined,
				{},
				{ sourceId: id },
				{ category: pick(['TEXT', 'agent', '']) },
				{ limit: pick([0, 1, 2.5, -1]) },
				{ sourceId: 'one', category: 'TEXT', limit: 1 },
			]),
		);
	else {
		const { value } = await both('', 'getEntry', 1 + Math.floor(random() * 60));
		if (value)
			await both(
				'',
				'manifest',
				value,
				pick([
					undefined,
					{},
					{
						name: pick([' ', 'Own', '😀']),
						description: pick(['', 'd']),
						slug: pick(['a-b', 'A', undefined]),
						now: 5,
					},
				]),
			);
	}
	if (round % 50 === 0) await dump();
}
await dump();
for (const row of [
	{
		id: 1,
		source_id: 's',
		external_id: 'e',
		name: 'n',
		description: '',
		content: 'c',
		category: null,
		tags: 'a, b,',
		metadata: '{"a":1}',
		fetched_at: 2,
	},
	{ id: 1, tags: '', metadata: '{', category: 'x' },
	{ id: 1, tags: null, metadata: null },
])
	await compare(`mapEntryRow ${JSON.stringify(row)}`, (ether) => ether.mapEntryRow(row));
server.closeAllConnections();
server.close();
console.log(`${total} comparisons, ${failures} differ`);
process.exitCode = failures ? 1 : 0;
