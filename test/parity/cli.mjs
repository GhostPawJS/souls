// Runs the same command lines against two CLIs and reports every difference in stdout, stderr and
// exit code. A native candidate reads the shared clock through a library that `dune build @clock`
// makes and FROZEN_CLOCK=_build/default/test/frozen_clock.so names.
// With RECORD=test/surface/recorded_cli.json, the answers of the reference are kept for the tests.
// Usage: node test/parity/cli.mjs <candidate> <reference.js> [seed] [commands]
import { spawnSync } from 'node:child_process';
import {
	mkdirSync,
	mkdtempSync,
	readdirSync,
	readFileSync,
	rmSync,
	statSync,
	writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { differences } from './database.mjs';
import { story } from './story.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const [seed = '1', commands = '6'] = process.argv.slice(4);
const root = mkdtempSync(join(tmpdir(), 'souls-parity-'));
let state = Number(seed) * 2654435761 + 1;
const random = () => {
	state = (Math.imul(state ^ (state >>> 15), 0x2c1b3c6d) + 0x9e3779b9) >>> 0;
	return ((state ^ (state >>> 13)) >>> 0) / 4294967296;
};
const pick = (list) => list[Math.floor(random() * list.length)];

// Both processes see the same clock, which advances by a few hours per command.
let clock = 1_780_000_000_000;
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
const { FROZEN_CLOCK, RECORD } = process.env;
const frozenLibrary = FROZEN_CLOCK ? resolve(FROZEN_CLOCK) : '';
const command = (file) =>
	file.endsWith('.js') ? [process.execPath, ['--import', frozen, file]] : [file, []];
function run(file, name, args, input, env) {
	const cwd = join(root, name);
	const [bin, prefix] = command(file);
	const result = spawnSync(bin, [...prefix, ...args], {
		cwd,
		input: input ?? '',
		encoding: 'utf8',
		env: {
			PATH: process.env.PATH,
			HOME: cwd,
			TZ: 'Europe/Berlin',
			SOULS_TEST_NOW: String(clock),
			DYLD_INSERT_LIBRARIES: frozenLibrary,
			LD_PRELOAD: frozenLibrary,
			...env,
		},
	});
	return { stdout: result.stdout, stderr: result.stderr, status: result.status ?? result.signal };
}
// Only paths and the build variant may differ.
const scrub = (text, name) =>
	text
		.replaceAll(join('/private', root, name), '<cwd>')
		.replaceAll(join(root, name), '<cwd>')
		.replace(/\((npm|binary, [a-z0-9-]+|library)\)/g, '(<variant>)')
		.replace(/"variant":"\w+"/g, '<variant>');

const words =
	'review careful tuesday Café mentor: Server likes coffee tea ÜBER python never always avoid the a user Maria: München 42 v2.1 naïve release tests first 😀'.split(
		' ',
	);
const text = (most = 7) =>
	Array.from({ length: 1 + Math.floor(random() * most) }, () => pick(words)).join(' ');
const names = ['Mentor', 'Fox', 'Über Coder', 'reviewer', '42', 'ext one'];
const slugs = ['mentor', 'fox', 'über-coder', 'reviewer'];
const id = (most = 9) => String(1 + Math.floor(random() * most));
const soul = () =>
	random() < 0.6
		? id(5)
		: pick([...names, ...slugs, 'ext:a-1', '99', '1.5', 'e2a5b1c0-1111-4222-8333-444455556666']);
const maybe = (chance, ...args) => (random() < chance ? args : []);
const when = () =>
	pick([
		'+3d',
		'+5h',
		'today',
		'tomorrow',
		'yesterday',
		'2026-05-01',
		'31.12.2026',
		'2026-02-30',
		'soon',
		'2026-06-01T10:00',
		'2026-06-01T10:00Z',
		'2026-06-01T10:00:05.25+02:00',
		'1780000000000',
		'none',
	]);
const tag = () => pick(['promise', 'event', 'work:a', 'work:b', 'Größe', '']);
const output = () => pick([[], [], ['--json'], ['--compact'], ['-q'], ['--json', '--compact']]);
const list = () => [
	...maybe(0.2, '--limit', pick(['1', '3', '0', '-1', '1000'])),
	...maybe(0.15, '--offset', pick(['1', '2', '-1'])),
	...maybe(0.15, '--all'),
];
const filters = () => [
	...maybe(0.4, '--soul', soul()),
	...maybe(0.3, '--tag', tag()),
	...maybe(0.1, '--tag', tag()),
	...maybe(0.1, '--tag-prefix', 'work:'),
	...maybe(0.1, '--exclude-tag', tag()),
	...maybe(0.2, '--state', pick(['open', 'done', 'dropped', 'x'])),
	...maybe(0.2, '--role', pick(['owner', '1', 'subject', 'x'])),
	...maybe(0.1, '--include-retired'),
	...maybe(0.1, '--include-superseded'),
];
const create = () => [
	'soul',
	'create',
	pick(names),
	'--essence',
	text(20),
	'--description',
	text(),
	...maybe(0.4, '--slug', pick(slugs)),
	...maybe(0.2, '--external-id', pick(['a-1', 'b-2'])),
];
const observe = () => [
	'shard',
	pick(['drop', 'add', 'observe']),
	text(12),
	'--source',
	pick(['chat', 'review', 'manual', 'tests', '']),
	'--soul-ids',
	soul(),
	...maybe(0.2, '--soul-ids', soul()),
	...maybe(0.3, '--tags', pick(['voice', 'work', '["a","b,c"]'])),
	...maybe(0.2, '--occurred-at', when()),
	...maybe(0.1, '--trace-ids', pick(['1', '1,2', 'x'])),
	...maybe(0.1, '--idempotency-key', id(3)),
	...maybe(0.1, '--ref', 'r1'),
	...maybe(0.1, '--sealed'),
];
const record = () => [
	'trace',
	'record',
	text(10),
	'--soul',
	soul() + pick(['', ':owner', ':counterpart', ':2', ':x']),
	...maybe(0.3, '--soul', `${soul()}:subject`),
	...maybe(0.5, '--tag', tag()),
	...maybe(0.4, '--due', when()),
	...maybe(0.3, '--weight', pick(['0.5', '1', 'none', '2', 'x'])),
	...maybe(0.2, '--supersedes', pick([id(), `${id()},${id()}`, 'x'])),
	...maybe(0.2, '--created-at', when()),
	...maybe(0.2, '--settled', pick(['done', 'dropped', 'x']), '--reason', text(3)),
	...maybe(0.1, '--at', when()),
	...maybe(0.1, '--import'),
	...maybe(0.1, '--tz', pick(['UTC', 'Asia/Tokyo', 'Nope/Zone'])),
];
const revision = () => [
	...maybe(0.3, '--reason', text(4)),
	...maybe(0.2, '--operator', pick(['fox', 'ann'])),
	...maybe(0.3, '--shard-ids', id()),
];
const steps = [
	create,
	observe,
	record,
	() => ['soul', 'show', soul(), ...maybe(0.3, '--view', pick(['evidence', 'profile', 'x']))],
	() => ['soul', 'list'],
	() => [
		'soul',
		'update',
		soul(),
		...maybe(0.6, '--essence', pick([text(15), '@@at', '@essence.txt', '@missing.txt', ''])),
		...maybe(0.3, '--name', pick(names)),
		...maybe(0.2, '--description', text()),
		...revision(),
	],
	() => ['soul', pick(['retire', 'awaken']), soul()],
	() => [
		'soul',
		pick(['config_set', 'config_get', 'config_list']),
		...maybe(0.7, '--key', pick(['strict', 'readiness', 'x'])),
		...maybe(0.5, '--value', pick(['true', 'false', 'legacy', 'converged'])),
	],
	() => ['shard', pick(['reveal', 'retract', 'supersede', 'show', 'history']), id(), ...revision()],
	() => ['shard', 'supersede', id(), '--content', text(), '--reason', 'better'],
	() => ['search', ...pick([[text(2)], ['careful'], ['"'], ['*'], []]), ...list()],
	() => ['search', text(1), '--soul-id', soul(), ...maybe(0.3, '--tags', 'voice')],
	() => [
		'review',
		pick(['list', 'maintenance', 'readiness', 'x']),
		...maybe(0.3, '--soul-id', soul()),
	],
	() => ['review', 'readiness', ...maybe(0.5, '--readiness', pick(['legacy', 'converged']))],
	() => [
		'refinement',
		pick(['add', 'apply']),
		soul(),
		'--principle',
		text(10),
		'--provenance',
		text(5),
		...maybe(0.7, '--shard-ids', id()),
		...maybe(0.2, '--shard-ids', id()),
		...revision(),
	],
	() => [
		'refinement',
		pick(['revise', 'revert', 'reactivate']),
		id(),
		'--principle',
		text(),
		...revision(),
	],
	() => ['refinement', 'cite', id(), id()],
	() => ['refinement', 'attune', soul()],
	() => [
		'level',
		pick(['validate', 'up']),
		soul(),
		'--plan',
		pick([
			'{"newEssence":"Grown wiser.","consolidations":[],"promotions":[],"carried":[1,2,3]}',
			'{"newEssence":"Grown.","consolidations":[{"traitIds":[1,2],"mergedPrinciple":"One.","mergedProvenance":"p"}],"promotions":[3],"carried":[]}',
			'{}',
			'nope',
		]),
	],
	() => ['level', 'revert', soul()],
	() => [
		'trace',
		'settle',
		id(),
		'--as',
		pick(['done', 'dropped']),
		'--reason',
		text(4),
		...maybe(0.2, '--at', when()),
	],
	() => [
		'trace',
		'revise',
		id(),
		...maybe(0.6, '--text', text()),
		...maybe(0.4, '--due', when()),
		...maybe(0.8, '--reason', 'moved'),
		...maybe(0.2, '--supersedes', id()),
		...maybe(0.2, '--weight', 'none'),
	],
	() => [
		'trace',
		pick(['link', 'unlink']),
		id(),
		'--soul',
		`${soul()}${pick(['', ':1', ':subject'])}`,
		...maybe(0.6, '--reason', 'r'),
	],
	() => ['trace', pick(['tag', 'untag']), id(), '--tag', tag(), ...maybe(0.6, '--reason', 'r')],
	() => ['trace', 'cite', id(), id()],
	() => [
		'trace',
		'roll',
		id(),
		'--reason',
		text(3),
		...maybe(0.8, '--next-due', when()),
		...maybe(0.3, '--as', 'dropped'),
		...maybe(0.3, '--text', text()),
	],
	() => ['trace', 'list', ...filters(), ...list(), ...maybe(0.2, '--due-before', when())],
	() => ['trace', 'search', text(2), ...filters(), ...list()],
	() => [
		'trace',
		'due',
		...filters(),
		...list(),
		...maybe(0.4, '--within', pick(['3d', '12h', 'x'])),
	],
	() => ['trace', pick(['show', 'history', 'chain']), id(14)],
	() => ['trace', 'changed', ...maybe(0.8, '--since', when()), ...list()],
	() => [
		'trace',
		'stats',
		...maybe(0.7, '--soul', soul()),
		...maybe(0.3, '--with', soul()),
		...maybe(0.2, '--half-life-days', '3'),
	],
	() => ['trace', 'compact', ...maybe(0.5, '--dry-run'), ...maybe(0.2, '--vacuum')],
	() => [
		'render',
		soul(),
		...maybe(0.3, '--budget', pick(['50', '300', '0', '-1', 'x'])),
		...maybe(0.3, '--provenance'),
		...maybe(0.3, '--order', pick(['density', 'citations', 'x'])),
		...maybe(0.4, '--into', pick(['prompt.md', 'new.md', 'none/x.md', '.'])),
		...maybe(0.2, '--marker', 'mine'),
		...maybe(0.2, '--traces', pick(['open', 'due'])),
		...maybe(0.1, '--expect-hash', pick(['none', 'abc'])),
	],
	() => [
		'diff',
		soul(),
		'--against',
		pick(['prompt.md', 'new.md', 'missing.md', '-', '.']),
		...maybe(0.2, '--marker', 'mine'),
	],
	() => ['review', soul(), ...maybe(0.5, '--no-change'), ...maybe(0.5, '--reason', text(4))],
	() => [
		'config',
		...pick([
			['list'],
			['get', 'strict'],
			['get', 'readiness'],
			['get', 'x'],
			['get'],
			['set', 'strict', pick(['true', 'false', 'x'])],
			['set', 'readiness', 'legacy'],
			['set', 'strict'],
			[],
			['nope'],
		]),
	],
	() => ['report', '--expect-ids', pick(['@ids.txt', '@missing.txt', '@-', 'x', '@.'])],
	() => [
		'trace',
		'record',
		'--batch',
		pick(['batch.jsonl', 'bad.jsonl', 'missing.jsonl']),
		...maybe(0.3, '--tz', 'UTC'),
		...maybe(0.2, '--import'),
		...maybe(0.2, '--created-at=2026-01-01'),
	],
];

const tools = [
	'search_souls',
	'review_souls',
	'inspect_souls_item',
	'observe_soul',
	'refine_soul',
	'level_up_soul',
	'manage_soul',
	'trace_soul',
	'review_traces',
];
const paths =
	'search,review,soul show,shard drop,shard drop-batch,shard reveal,shard retract,shard supersede,shard show,shard history,refinement apply,refinement add,refinement revise,refinement revert,refinement reactivate,refinement cite,refinement attune,level validate,level up,level revert,soul create,soul update,soul retire,soul awaken,soul config_set,soul list,shard add,shard observe'
		.split(',')
		.map((path) => path.split(' '));
const verbs =
	'record,roll,compact,revise,settle,link,unlink,tag,untag,cite,list,search,due,show,history,chain,changed,stats,record_batch,nope'.split(
		',',
	);
const fixed = [
	[],
	...[
		'--help|-h|help|--version|-V|-v|version|--version --short|--version --json|--version --json --short|--version -q|version --json|-- --version',
		'tools|tools --json|tools --quiet|skill|skill --list|skill --help|skill --short|skill nope|skill nope --json|skill a b',
		'help soul|help trace|soul|soul --help|soul nope|nope|nope --json|nope -q --json|--nope|sou --help|soul list foo --help|completions|completions bash|completions zsh|completions fish --json|completions nope|completions bash -q',
		'search|search x --nope|search x --limt 3|search x --limit|search x --limit abc|search x --limit 1.5|search x y|search x --limit=2|search x --no-all|search x --no-limit|--db|--db --json|--db=|--db= tools|--db other.db tools|--db=other.db tools|search x --db=other.db|search x --db other.db --json|search -x',
		'render|render --help|diff -h|config --help|report --help -q|render Fox --nope|render Fox --no-budget|render Fox Mentor|diff Fox|review --help|review Fox --no-change=true|review Fox --rea x|report|report x|config set',
		'describe|describe nope|call|call nope|call --help|call search_souls --help|call nope --help|call search_souls|call search_souls {}|call search_souls nope|call search_souls {|call search_souls {} x|call Search-Souls {"query":"review"} --compact|call search_souls {"query":5}|call search_souls null|call search_souls []',
		'call manage_soul {}|call manage_soul {"action":"create"}|call manage_soul {"action":"x"}|call manage_soul {"action":"retire","soulId":99}|call observe_soul {"action":"drop"}|call refine_soul {"action":"add_trait"}|call level_up_soul {"soulId":1,"action":"execute"}|call trace_soul {"action":"record"}|call trace_soul {"action":"roll"}|call review_traces {"view":"search"}|call review_traces {"view":"stats"}|call inspect_souls_item {"soulId":1.5}|call inspect_souls_item {"soulId":"Fox"}',
		'search_souls --query review|search-souls --query review --limit 2|searchsouls --query review|SearchSouls|search_souls --nope 1|search_souls x|search_souls --query|search_souls --limit x|review_traces --view list --all|review_traces --view list --all maybe|review_traces --view list --tag a --tag b|observe_soul --action drop --content x --source y --soul-ids 1 --soulIds 2|observe_soul --action drop --content x --source y --soul-ids [1,2]|observe_soul --action drop --content x --source y --soul-ids Fox|observe_soul --action drop --soul-ids [1|inspect_souls_item --soul-id 1 --json|inspect_souls_item --soul-id Fox',
		'--busy-timeout x search a|--busy-timeout|--busy-timeout=5 soul list|--busy-timeout 5 soul list|--busy-timeout= soul list|soul list -- --busy-timeout|trace record --batch|trace record --batch --x|trace record --batch=batch.jsonl --soul Fox|trace record --batch batch.jsonl --help',
		'refinement revise 1 --trait-id 2 --principle x|refinement revise 1 --trait-id 1 --principle x|soul update 1 --essence @|soul update 1 --essence @- --operator me|shard drop-batch --shards nope|shard add --batch @shards.json|shard add --batch=@shards.jsonl|shard drop-batch --shards @missing|shard add --batch|shard drop --shards 1|soul show|soul show nope|soul show 1 2|soul show 99 --json|soul show 1 --no-color',
	].flatMap((group) => group.split('|').map((line) => line.split(' '))),
	...tools.flatMap((tool) => [
		['describe', tool],
		['call', tool, '--help'],
		[tool],
		['call', tool, '{"action":7}'],
	]),
	...paths.flatMap((path) => [
		[...path, '--help'],
		['help', ...path],
		path,
		[...path, '--json', 'zzz'],
	]),
	...verbs.flatMap((verb) => [
		['trace', verb, '--help'],
		['trace', verb],
		['trace', verb, '--nope'],
	]),
	...'observe-behavior-well,record-and-settle-traces,run-maintenance-pass,produce-trait-proposals-from-evidence,judge-consolidation-versus-promotion,execute-level-up-plan,bootstrap-new-soul,detect-and-fix-regression,review-soul-health'
		.split(',')
		.map((name) => ['skill', name]),
	['shard', 'drop', '--', '-dash content', '--source'],
	['soul', 'create', 'x'],
	['soul', 'create', '', '--essence', 'e', '--description', 'd'],
	['soul', 'update', '1', '--essence', 'New words.', '--operator', 'me'],
	['soul', 'update', '1', '--essence', ''],
];
const withInput = [
	[['call', 'search_souls', '-'], '{"query":"review"}'],
	[['search', '-'], '{"query":"review"}'],
	[['search'], '{"query":"review","limit":1}'],
	[['search'], '[1]'],
	[['search'], '{bad'],
	[['search', '--limit', '1', '-'], '{"query":"review","limit":5}'],
	[['soul', 'update', '1', '--essence', '@-'], '@from stdin'],
	[['soul', 'update', '1', '--essence=@-'], 'plain'],
	[
		['shard', 'drop-batch', '--shards', '@-'],
		'{"content":"a","source":"b","soulIds":[1]}\r\n\n{"content":"c","source":"b","soulIds":["Fox"]}',
	],
	[['shard', 'drop-batch', '-'], '{"shards":[{"content":"q","source":"b","soulIds":[1]}]}'],
	[
		['trace', 'record', '--batch', '-'],
		'{"text":"a","souls":[{"soul":"Fox"}]}\n\n{"text":"b","souls":[{"soul":1,"role":"subject"}]}',
	],
	[
		['trace', 'record', '--batch', '-', '--json'],
		'{"text":"a","souls":[{"soul":"Fox"}]}\n{"text":""}',
	],
	[['trace', 'record', '-'], '{"text":"via stdin","soul":["Fox:owner"],"due":"none"}'],
	[['diff', '1', '--against', '-'], 'some\ntext\n'],
	[['report', '--expect-ids', '@-'], 'a-1\r\n zz \n\n'],
	[['call', 'manage_soul'], ''],
	[['soul', 'show'], '{"soulId":1}'],
];

let total = 0;
let failures = 0;
const statuses = {};
const recorded = [];
function compare(args, input, env) {
	const a = run(candidate, 'a', args, input, env);
	const b = run(reference, 'b', args, input, env);
	statuses[b.status] = (statuses[b.status] ?? 0) + 1;
	total++;
	const { stdout, stderr, status } = b;
	const said = [stdout, stderr].map((text) => scrub(text, 'b'));
	recorded.push([clock, args, input ?? '', env ?? {}, status, ...said]);
	clock += Math.floor(random() * 4e7);
	for (const key of ['stdout', 'stderr', 'status']) {
		const [left, right] = [a[key], b[key]].map((value, index) =>
			typeof value === 'string' ? scrub(value, index ? 'b' : 'a') : value,
		);
		if (left === right) continue;
		failures++;
		if (failures > 40) return;
		const l = String(left).split('\n');
		const r = String(right).split('\n');
		const at = l.findIndex((line, index) => line !== r[index]);
		console.log(
			`✗ ${JSON.stringify(args)}${input ? ` < ${JSON.stringify(input)}` : ''} [${key}]\n  new: ${JSON.stringify((l[at] ?? '<missing>').slice(0, 400))}\n  old: ${JSON.stringify((r[at] ?? '<missing>').slice(0, 400))}`,
		);
		return;
	}
}
const files = {
	'essence.txt': 'From a file. ÄÖ\n',
	'prompt.md': '# Prompt\n<!-- souls:begin -->\nold\n<!-- souls:end -->\nrest\n',
	'twice.md': '<!-- souls:end -->\n<!-- souls:begin -->\n',
	'ids.txt': 'a-1\nc-3\r\n\n',
	'batch.jsonl':
		'{"text":"one","souls":[{"soul":1}]}\n\n{"text":"two","souls":[{"soul":"Fox"}],"tags":["x"]}\n',
	'bad.jsonl': '{"text":"one","souls":[{"soul":1}]}\nnope\n',
	'shards.json': '[{"content":"from file","source":"f","soulIds":[1]}]',
	'shards.jsonl':
		'{"content":"l1","source":"f","soulIds":[1]}\n{"content":"l2","source":"f","soulIds":[1]}',
};
for (const name of ['a', 'b']) {
	mkdirSync(join(root, name));
	for (const [path, content] of Object.entries(files))
		writeFileSync(join(root, name, path), content);
}
if (commands === 'fixed') {
	for (let n = 0; n < 4; n++) compare(create());
	for (let n = 0; n < 4; n++) compare(observe());
	for (let n = 0; n < 4; n++) compare(record());
	for (const args of fixed) compare(args);
	for (const [args, input] of withInput) compare(args, input);
	compare(['soul', 'list'], '', { GHOSTPAW_OUTPUT: 'json' });
	compare(['soul', 'list'], '', { GHOSTPAW_QUIET: '1' });
	compare(['soul', 'list'], '', { GHOSTPAW_SOULS_DB: 'env.db' });
	compare(['soul', 'list'], '', { GHOSTPAW_SOULS_BUSY_TIMEOUT: 'x' });
	compare(['tools'], '', { GHOSTPAW_SOULS_BUSY_TIMEOUT: 'x' });
	compare(['call', 'search_souls', '{}'], '', { GHOSTPAW_SOULS_BUSY_TIMEOUT: '-1' });
	compare(['config', 'list'], '', { GHOSTPAW_SOULS_STRICT: 'YES' });
	for (const db of ['ids.txt/x/y.db', 'ids.txt', '.', '']) {
		compare(['soul', 'list'], '', { GHOSTPAW_SOULS_DB: db });
		compare(['call', 'review_souls', '{"view":"list"}'], '', { GHOSTPAW_SOULS_DB: db });
		compare(['render', '1'], '', { GHOSTPAW_SOULS_DB: db });
	}
	// Errors about URLs have a class of their own in Node.js, which only `call` shows.
	for (const db of [
		'file://host/x.db',
		'file:///nope%2Fx.db',
		'file://localhost/dev/null/x.db',
		'file:///dev/null%00x',
		'file:///nope%00/x.db',
		'file:///nope%zz.db',
		'file:///nope%2',
		'file:///nope%FF.db',
	])
		compare(['soul', 'list'], '', { GHOSTPAW_SOULS_DB: db });
	for (const [args, input] of story) compare(args, input, { GHOSTPAW_SOULS_DB: 'story.db' });
	if (!RECORD) compare(['--db', pathToFileURL(join(root, 'shared x.db')).href, 'soul', 'list']);
} else
	for (let n = 0; n < Number(commands); n++)
		compare([...pick(n < 10 ? steps.slice(0, 3) : steps)(), ...output()]);
const written = (name) =>
	readdirSync(join(root, name), { withFileTypes: true })
		.filter((entry) => entry.isFile() && !/\.db|-(wal|shm)$/.test(entry.name))
		.map(({ name: file }) => {
			const path = join(root, name, file);
			return `${file} ${statSync(path).mode.toString(8)} ${readFileSync(path, 'hex')}`;
		})
		.sort();
const [ours, theirs] = ['a', 'b'].map(written);
for (const file of new Set([...ours, ...theirs]))
	if (!ours.includes(file) || !theirs.includes(file)) {
		failures++;
		console.log(`✗ only one side has the file ${file.slice(0, 200)}`);
	}
for (const file of commands === 'fixed'
	? ['.ghostpaw/souls.db', 'story.db']
	: ['.ghostpaw/souls.db'])
	for (const problem of differences(join(root, 'a', file), join(root, 'b', file), (json, side) =>
		scrub(json, 'ab'[side]),
	)) {
		failures++;
		console.log(`✗ database ${problem}`);
	}
if (RECORD)
	writeFileSync(
		RECORD,
		`{\n"files": ${JSON.stringify(files)},\n"steps": [\n${recorded.map((step) => JSON.stringify(step)).join(',\n')}\n]}\n`,
	);
rmSync(root, { recursive: true });
console.log(`${total} commands, ${failures} differences, exit codes ${JSON.stringify(statuses)}`);
process.exitCode = failures ? 1 : 0;
