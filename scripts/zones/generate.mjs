// Derives native/zones_data.ml from this Node's own time zones, so the native build knows the same
// zones, offsets and British abbreviations as the npm build, on systems without zone files too.
// Run with: node scripts/zones/generate.mjs [/usr/share/zoneinfo]
import { readdirSync, statSync, writeFileSync } from 'node:fs';

const DAY = 86_400;
/** Shorter than any time between two changes that cancel out. */
const STRIDE = 2 * DAY;
const FIRST = Date.UTC(1800, 0, 1) / 1000;
const LAST = Date.UTC(2200, 0, 1) / 1000;
/** Names that ICU accepts although no zone file has them: a scan of all words in Node found no more. */
const legacy = `ACT AET AGT ART AST BET BST CAT CNT CST CTT EAT ECT IET IST JST MIT NET NST PLT PNT PRT PST SST VST
	SystemV/AST4 SystemV/AST4ADT SystemV/CST6 SystemV/CST6CDT SystemV/EST5 SystemV/EST5EDT SystemV/HST10
	SystemV/MST7 SystemV/MST7MDT SystemV/PST8 SystemV/PST8PDT SystemV/YST9 SystemV/YST9YDT
	Canada/East-Saskatchewan US/Pacific-New`;

function candidates(directory, prefix = '') {
	return readdirSync(directory).flatMap((entry) => {
		const path = `${directory}/${entry}`;
		return statSync(path).isDirectory()
			? candidates(path, `${prefix}${entry}/`)
			: [`${prefix}${entry}`];
	});
}
const isZone = (name) => {
	try {
		return Boolean(new Intl.DateTimeFormat('en', { timeZone: name }));
	} catch {
		return false;
	}
};
const names = [
	...new Set([
		...Intl.supportedValuesOf('timeZone'),
		...candidates(process.argv[2] ?? '/usr/share/zoneinfo'),
		...legacy.split(/\s+/),
	]),
]
	.filter(isZone)
	.sort((a, b) => (a.toLowerCase() < b.toLowerCase() ? -1 : 1));

/** Seconds that a zone's time is ahead of UTC. `Date` is of no use here: V8 guesses between the
 *  offsets it has cached, and errs where clocks changed twice within days. */
function offsets(zone) {
	const format = new Intl.DateTimeFormat('en-US', { timeZone: zone, timeZoneName: 'longOffset' });
	return (second) => {
		const text = format.format(second * 1000);
		const match = /GMT(?:([+-])(\d+):(\d+)(?::(\d+))?)?$/.exec(text);
		if (!match) throw new Error(`No offset in ${text}`);
		const [, sign, hours = 0, minutes = 0, seconds = 0] = match;
		return (sign === '-' ? -1 : 1) * (hours * 3600 + minutes * 60 + Number(seconds)) + 0;
	};
}
/** The first second of `(low, high]` at which `read` no longer gives what it gives at `low`. */
function change(read, low, high) {
	const before = read(low);
	while (high - low > 1) {
		const middle = Math.floor((low + high) / 2);
		if (read(middle) === before) low = middle;
		else high = middle;
	}
	return high;
}
function generic(seconds) {
	const size = Math.abs(seconds);
	const pad = (value) => String(value).padStart(2, '0');
	const [hours, minutes, rest] = [Math.floor(size / 3600), Math.floor(size / 60) % 60, size % 60];
	const tail = `${minutes || rest ? `:${pad(minutes)}` : ''}${rest ? `:${pad(rest)}` : ''}`;
	return size === 0 ? 'GMT+0' : `GMT${seconds < 0 ? '-' : '+'}${hours}${tail}`;
}

/** `[[second, "offset name"]...]`, beginning at minus infinity. */
function history(zone) {
	const offset = offsets(zone);
	const format = new Intl.DateTimeFormat('en-GB', { timeZone: zone, timeZoneName: 'short' });
	const label = (second) =>
		format.formatToParts(second * 1000).find((part) => part.type === 'timeZoneName').value;
	const state = (second) => {
		const seconds = offset(second);
		const name = label(second);
		return name === generic(seconds) ? `${seconds}` : `${seconds} ${name}`;
	};
	const jumps = [];
	for (let at = FIRST, before = offset(FIRST); at < LAST; at += STRIDE) {
		const after = offset(at + STRIDE);
		if (after === before) continue;
		// Two changes within a stride, as Simferopol had in 1944, are found one after the other.
		for (let from = at; offset(from) !== after; ) {
			from = change(offset, from, at + STRIDE);
			jumps.push(from);
		}
		before = after;
	}
	const found = [[-Infinity, state(FIRST)]];
	const add = (second, value) => {
		if (found.at(-1)[1] !== value) found.push([second, value]);
	};
	for (const [index, start] of [FIRST, ...jumps].entries()) {
		const end = jumps[index] ?? LAST;
		add(start, state(start));
		// Abbreviations may change while the offset stays.
		for (let at = start; at < end - 1; ) {
			const next = Math.min(at + 60 * DAY, end - 1);
			if (label(next) !== label(at)) {
				const second = change(label, at, next);
				add(second, state(second));
			}
			at = next;
		}
	}
	return found;
}

const year = (second) => new Date(second * 1000).getUTCFullYear();
/** The first `weekday` of a month from `day` on, in seconds. */
function dayFrom(ofYear, month, day, weekday) {
	const first = Date.UTC(ofYear, month, day) / 1000;
	return first + ((weekday - new Date(first * 1000).getUTCDay() + 7) % 7) * DAY;
}

/** Splits off the yearly rule that the last transitions follow. */
function withRule(found) {
	const last = 2199;
	const inYear = (wanted) => found.filter(([second]) => year(second) === wanted);
	if (inYear(last).length !== 2) return [found, []];
	const rules = [0, 1].map((which) => {
		const samples = [];
		for (let y = last - 60; y <= last; y++) {
			const [second, value] = inYear(y)[which];
			const before = found[found.findIndex(([at]) => at === second) - 1][1];
			samples.push({ second, value, local: second + Number.parseInt(before, 10) });
		}
		// The end of a last Thursday is better not taken for the start of a Friday, maybe in November.
		const months = (earlier) =>
			new Set(samples.map((sample) => new Date((sample.local - earlier) * 1000).getUTCMonth()));
		const earlier = months(0).size === 1 ? 0 : 1;
		const dates = samples.map((sample) => new Date((sample.local - earlier) * 1000));
		const { value, second } = samples[0];
		const [local] = dates;
		const day = Math.min(...dates.map((date) => date.getUTCDate()));
		const rule = { month: local.getUTCMonth(), day, weekday: local.getUTCDay(), value };
		const date = dayFrom(year(second), rule.month, day, rule.weekday);
		return { ...rule, seconds: second - date };
	});
	const at = (rule, y) => dayFrom(y, rule.month, rule.day, rule.weekday) + rule.seconds;
	const follows = (y) => {
		const actual = inYear(y);
		return (
			actual.length === 2 &&
			rules.every((rule, which) => {
				const [second, value] = actual[which];
				return second === at(rule, y) && value === rule.value;
			})
		);
	};
	if (!follows(last)) throw new Error('No yearly rule');
	let first = last;
	while (follows(first - 1)) first -= 1;
	return [found.filter(([second]) => second < Date.UTC(first, 0, 1) / 1000), rules, first];
}

function encode(zone) {
	const [explicit, rules, first] = withRule(history(zone));
	const types = [
		...new Set([...explicit, ...rules.map((rule) => [0, rule.value])].map(([, v]) => v)),
	];
	const steps = explicit.slice(1).map(([second, value], index) => {
		const previous = index === 0 ? FIRST : explicit[index][0];
		return `${(second - previous).toString(36)} ${types.indexOf(value)}`;
	});
	const yearly = rules.map(
		({ month, day, weekday, seconds, value }) =>
			`${month + 1} ${day} ${weekday} ${seconds} ${types.indexOf(value)}`,
	);
	if (first) yearly.unshift(first);
	return [types, steps, yearly].map((part) => part.join(',')).join('|');
}

const zones = new Map();
const aliases = new Map();
for (const name of names) {
	const format = new Intl.DateTimeFormat('en-GB', { timeZone: name, timeZoneName: 'short' });
	// Some aliases of UTC, by their canonical name, still call themselves GMT.
	const key = [format.resolvedOptions().timeZone, format.format(0)].join();
	if (!aliases.has(key)) aliases.set(key, encode(name));
	const text = aliases.get(key);
	zones.set(text, [...(zones.get(text) ?? []), name]);
}
const texts = [...zones.keys()];
// OCaml skips the blanks that begin a continued line, so lines only end after a comma.
const wrap = (text) => text.replace(/(.{1,95},)(?=.)/g, '$1\\\n   ');
writeFileSync(
	new URL('../../native/zones_data.ml', import.meta.url),
	`(* Generated by scripts/zones/generate.mjs from tzdata ${process.versions.tz}. Do not edit. *)

(* Each zone: its kinds of time (seconds ahead of UTC, British abbreviation where there is one), its
   changes since 1800 (seconds since the one before, kind), then a year and the two changes of every year from then on
   (month, first possible day, weekday, seconds after that midnight in UTC, kind). *)
let zones = [|
${texts.map((text) => `  "${wrap(text)}";`).join('\n')}
|]

(* Every accepted name, sorted without regard to case, and the place of its zone above. *)
let names = [|
${names.map((name) => `  ("${name}", ${texts.findIndex((text) => zones.get(text).includes(name))});`).join('\n')}
|]
`,
);
