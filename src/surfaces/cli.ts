import { type Readable, Writable } from 'node:stream';
import { CliUsageError } from './cli_args.ts';
import { runCliCommand } from './cli_commands.ts';
import { cliVersion } from './cli_version.ts';
import { schemaExample } from './schema_example.ts';
import { schemaRows } from './schema_rows.ts';
import { isErrorResult, type JsonSchema, type SurfaceTool } from './surface_types.ts';
import { traceBatchArgs } from './trace_cli_io.ts';
import { validateInput } from './validate_input.ts';

export interface ToolCliOptions<TCtx> {
	bin: string;
	version: string;
	description: string;
	tools: readonly SurfaceTool<TCtx>[];
	defaultDbPath?: () => string | undefined;
	openContext(opts: { db?: string }, readOnly?: boolean): TCtx | Promise<TCtx>;
	closeContext?: (ctx: TCtx) => void | Promise<void>;
	customCommand?: (argv: string[], options: ToolCliOptions<TCtx>) => Promise<number | undefined>;
	resolveReference?: (ctx: TCtx, ref: string) => number;
	prepareInput?: (input: Record<string, unknown>, toolName: string) => void;
	commands?: {
		mcp?: (opts: { db?: string; readOnly?: boolean }) => unknown | Promise<unknown>;
		skill?: () => string | Promise<string>;
		guides?: readonly { name: string; description: string; content: string }[];
	};
	stdin?: Readable & { isTTY?: boolean };
	stdout?: Writable;
	stderr?: Writable;
}
export async function runToolCli<TCtx>(
	argv: string[],
	options: ToolCliOptions<TCtx>,
): Promise<number> {
	const previousTimeout = process.env.GHOSTPAW_SOULS_BUSY_TIMEOUT;
	const previousTimings = process.env.GHOSTPAW_SOULS_TIMINGS;
	try {
		return await runToolCliWithOptions(argv, options);
	} finally {
		if (previousTimeout === undefined) delete process.env.GHOSTPAW_SOULS_BUSY_TIMEOUT;
		else process.env.GHOSTPAW_SOULS_BUSY_TIMEOUT = previousTimeout;
		if (previousTimings === undefined) delete process.env.GHOSTPAW_SOULS_TIMINGS;
		else process.env.GHOSTPAW_SOULS_TIMINGS = previousTimings;
	}
}

async function runToolCliWithOptions<TCtx>(
	argv: string[],
	options: ToolCliOptions<TCtx>,
): Promise<number> {
	argv = [...argv];
	let readOnly = false;
	for (let i = 0; i < argv.length; i++) {
		if (argv[i] === '--') break;
		if (argv[i] === '--read-only') {
			readOnly = true;
			argv.splice(i--, 1);
		} else if (argv[i] === '--timings') {
			process.env.GHOSTPAW_SOULS_TIMINGS = '1';
			argv.splice(i--, 1);
		} else if (argv[i] === '--busy-timeout' || argv[i]?.startsWith('--busy-timeout=')) {
			const inline = argv[i]?.includes('=');
			const value = inline ? argv[i]?.split('=')[1] : argv[i + 1];
			if (!value || !/^\d+$/.test(value) || !Number.isSafeInteger(Number(value))) {
				(options.stderr ?? process.stderr).write(
					'busy-timeout must be a non-negative integer in milliseconds\n',
				);
				return 2;
			}
			process.env.GHOSTPAW_SOULS_BUSY_TIMEOUT = value;
			argv.splice(i, inline ? 1 : 2);
			i--;
		}
	}
	try {
		argv = (await traceBatchArgs(argv, options)) ?? argv;
	} catch (error) {
		(options.stderr ?? process.stderr).write(
			`${error instanceof Error ? error.message : String(error)}\n`,
		);
		return 2;
	}
	argv = argv.map((arg) => (arg === '-q' ? '--quiet' : arg));
	if (process.env.GHOSTPAW_OUTPUT === 'json' && !argv.includes('--json'))
		argv = [...argv, '--json'];
	const originalOptions = options;
	let noticed = false;
	const notice = (opts: { db?: string }) => {
		const path = opts.db === undefined ? originalOptions.defaultDbPath?.() : undefined;
		if (
			!noticed &&
			path !== undefined &&
			!argv.includes('--quiet') &&
			process.env.GHOSTPAW_QUIET !== '1'
		) {
			noticed = true;
			(originalOptions.stderr ?? process.stderr).write(`using default db ${path}\n`);
		}
	};
	options = {
		...options,
		openContext: (opts, read) => {
			if (readOnly && !read) throw new CliUsageError('--read-only refuses writes');
			notice(opts);
			return originalOptions.openContext(opts, read);
		},
		...(options.commands?.mcp
			? {
					commands: {
						...options.commands,
						mcp: (opts: { db?: string }) => {
							notice(opts);
							return originalOptions.commands?.mcp?.(readOnly ? { ...opts, readOnly } : opts);
						},
					},
				}
			: {}),
	};
	const end = argv.indexOf('--');
	const versionArgs = argv.slice(0, end < 0 ? argv.length : end);
	if (versionArgs.some((arg) => ['--version', '-V', '-v'].includes(arg))) {
		if (!argv.includes('--quiet'))
			(options.stdout ?? process.stdout).write(
				`${cliVersion(options.version, {
					format: versionArgs.includes('--json')
						? 'json'
						: versionArgs.includes('--short')
							? 'short'
							: undefined,
				})}\n`,
			);
		return 0;
	}
	const custom = await options.customCommand?.(argv, options);
	if (custom !== undefined) return custom;
	const modern = await runCliCommand(argv, options);
	if (modern !== undefined) return modern;
	const quiet = argv.includes('--quiet');
	const explicitJson = argv.includes('--json') && !argv.includes('tools');
	if (quiet)
		options = {
			...options,
			stdout: new Writable({
				write(_chunk, _encoding, cb) {
					cb();
				},
			}),
		};
	const stdout = options.stdout ?? process.stdout;
	const stderr = options.stderr ?? process.stderr;
	const stdin = options.stdin ?? process.stdin;
	const args = argv.filter(
		(arg) => arg !== '--quiet' && arg !== '--no-color' && !(explicitJson && arg === '--json'),
	);
	let db: string | undefined;
	let compact = false;
	const fail = (message: string, code = 2) => {
		stderr.write(`${message}\n`);
		if (explicitJson)
			stdout.write(`${JSON.stringify({ ok: false, error: { code: 'cli_error', message } })}\n`);
		return code;
	};
	for (let i = 0; i < args.length; i++) {
		if (args[i] === '--db') {
			if (!args[i + 1] || args[i + 1]?.startsWith('--')) return fail('--db requires a path');
			db = args[i + 1];
			args.splice(i, 2);
			i--;
		} else if (args[i]?.startsWith('--db=')) {
			db = args[i]?.slice(5);
			if (!db) return fail('--db requires a path');
			args.splice(i--, 1);
		} else if (args[i] === '--compact') {
			compact = true;
			args.splice(i, 1);
			i--;
		}
	}
	const ctxOptions = db === undefined ? {} : { db };
	const command = args.shift() ?? 'help';
	const normalize = (name: string) => name.replace(/[-_]/g, '').toLowerCase();
	if (['help', '--help', '-h'].includes(command)) {
		stdout.write(
			`${options.bin} ${options.version}\n${options.description}\n\nUsage: ${options.bin} [--db path] <command>\nCommands: tools [--json], describe <tool>, call <tool> [JSON|-], <tool> --parameter value, migrate, mcp, skill\nOptions: --read-only, --help, --version, --compact\nVersion formats: --version --short, --version --json\n\n${options.tools.map((tool) => `${tool.name}  ${tool.description}`).join('\n')}\n`,
		);
		return 0;
	}
	if (['--version', '-V', '-v', 'version'].includes(command)) {
		stdout.write(`${cliVersion(options.version)}\n`);
		return 0;
	}
	if (command === 'tools') {
		stdout.write(
			args.includes('--json')
				? `${JSON.stringify(
						options.tools.map(({ handler: _handler, cli: _cli, ...tool }) => tool),
						null,
						2,
					)}\n`
				: `${options.tools.map((tool) => `${tool.name}\t${tool.description.replace(/\s+/g, ' ')}`).join('\n')}\n`,
		);
		return 0;
	}
	if (command === 'skill') {
		if (!options.commands?.skill) return fail('skill command unavailable');
		if (args.length > 1) return fail('Expected one guide name');
		const guide = args[0];
		if (guide === '--help' || guide === '-h') {
			stdout.write(
				`Usage:\n  ${options.bin} skill\n  ${options.bin} skill --short  Compact cheat sheet\n  ${options.bin} skill --list\n  ${options.bin} skill <guide>\n`,
			);
		} else if (guide === '--short') {
			stdout.write(renderShortSkill(options));
		} else if (guide === '--list') {
			stdout.write(
				`${(options.commands.guides ?? [])
					.map((item) => `${item.name}  ${item.description.replace(/\s+/g, ' ')}`)
					.join('\n')}\n`,
			);
		} else if (guide) {
			const item = options.commands.guides?.find((item) => item.name === guide);
			if (!item) return fail(`unknown guide ${guide}; run ${options.bin} skill --list`, 1);
			stdout.write(item.content);
		} else stdout.write(await options.commands.skill());
		return 0;
	}
	if (command === 'mcp') {
		if (!options.commands?.mcp) return fail('mcp command unavailable');
		await options.commands.mcp(ctxOptions);
		return 0;
	}
	if (command === 'call' && (args.includes('--help') || args.includes('-h'))) {
		const target = args.find((arg) => !arg.startsWith('-'));
		const tool = options.tools.find((t) => normalize(t.name) === normalize(target ?? ''));
		if (target && !tool) return fail(`Unknown tool: ${target}`);
		stdout.write(
			`Usage: ${options.bin} call <tool> [JSON|-]\n${
				tool
					? `${tool.name}\n${schemaRows(tool.inputSchema)
							.map((row) => `${row.name} | ${row.type} | ${row.description}`)
							.join(
								'\n',
							)}\nExample: ${options.bin} call ${tool.name} '${JSON.stringify(schemaExample(tool.inputSchema, tool.name))}'`
					: options.tools.map((t) => `${t.name}  ${t.description}`).join('\n')
			}\n`,
		);
		return 0;
	}
	const name = command === 'call' || command === 'describe' ? args.shift() : command;
	const tool = options.tools.find((tool) => normalize(tool.name) === normalize(name ?? ''));
	if (!tool) return fail(`Unknown tool: ${name ?? ''}`);
	if (command === 'describe') {
		stdout.write(
			`${tool.name}\n${tool.description}\nUse when: ${tool.whenToUse ?? ''}\nNot for: ${tool.whenNotToUse ?? ''}\nRead only: ${tool.readOnly ?? false}\n\nParameter | Type | Required | Description\n${schemaRows(
				tool.inputSchema,
			)
				.map((row) => `${row.name} | ${row.type} | ${row.required} | ${row.description}`)
				.join('\n')}\n\n${JSON.stringify(tool.inputSchema, null, 2)}\n`,
		);
		return 0;
	}
	let input: unknown = {};
	try {
		const readStdin = async () => {
			let text = '';
			for await (const chunk of stdin) text += String(chunk);
			return text;
		};
		if (command === 'call') {
			if (args.length > 1) return fail('Expected a single JSON argument');
			const raw = args[0];
			input = JSON.parse(
				raw === '-' || (raw === undefined && !stdin.isTTY) ? await readStdin() : (raw ?? '{}'),
			);
		} else {
			const values: Record<string, unknown> = {};
			const coerce = (value: string, schema: JsonSchema): unknown => {
				if (schema.type === 'number' || schema.type === 'integer') return Number(value);
				if (schema.type === 'boolean') {
					if (!['true', 'false'].includes(value)) throw new Error('Expected true or false');
					return value === 'true';
				}
				if (schema.type === 'object' || schema.type === 'array') return JSON.parse(value);
				if (schema.oneOf) {
					for (const branch of schema.oneOf) {
						try {
							const converted = coerce(value, branch);
							if (!validateInput(branch, converted).length) return converted;
						} catch {
							/* Try the next schema. */
						}
					}
				}
				return value;
			};
			while (args.length) {
				const flag = args.shift();
				if (!flag?.startsWith('--')) return fail(`Expected parameter flag: ${flag}`);
				const equal = flag.indexOf('=');
				const key = equal === -1 ? flag.slice(2) : flag.slice(2, equal);
				const property = Object.keys(tool.inputSchema.properties ?? {}).find(
					(name) => normalize(name) === normalize(key),
				);
				if (!property) return fail(`Unknown parameter: ${key}`);
				const schema = tool.inputSchema.properties?.[property] as JsonSchema;
				const raw =
					equal === -1
						? schema.type === 'boolean' && (!args[0] || args[0].startsWith('--'))
							? 'true'
							: args.shift()
						: flag.slice(equal + 1);
				if (raw === undefined) return fail(`Missing value: ${key}`);
				if (schema.type === 'array' && !raw.startsWith('[')) {
					const prior = values[property];
					values[property] = [
						...(Array.isArray(prior) ? prior : []),
						coerce(raw, schema.items ?? {}),
					];
				} else values[property] = coerce(raw, schema);
			}
			input = values;
		}
	} catch (cause) {
		return fail(`Invalid input: ${cause instanceof Error ? cause.message : String(cause)}`, 1);
	}
	const errors = validateInput(tool.inputSchema, input);
	if (errors.length)
		return fail(
			`${errors.join('\n')}; pass ${JSON.stringify(schemaExample(tool.inputSchema, tool.name, (input as Record<string, unknown> | null)?.action as string | undefined))}`,
			1,
		);
	let context: TCtx;
	try {
		context = await options.openContext(ctxOptions, tool.readOnly);
	} catch (cause) {
		return fail(
			cause instanceof Error ? cause.message : String(cause),
			cause instanceof CliUsageError
				? 2
				: cause instanceof Error && cause.name === 'SoulsNotFoundError'
					? 3
					: 1,
		);
	}
	try {
		const result = await tool.handler(context, input as Record<string, unknown>);
		const batch =
			tool.name === 'trace_soul' && (input as { action?: string }).action === 'record_batch';
		const value = result as { ok?: boolean; data?: unknown; truncated?: boolean };
		const page = (value.data && !Array.isArray(value.data) ? value.data : value) as {
			truncated?: boolean;
			headsTruncated?: boolean;
		};
		if (page.truncated || page.headsTruncated)
			stderr.write('Results truncated; use --all or --limit with --offset to continue.\n');
		if (batch && value.ok)
			stdout.write(
				explicitJson || !(stdout as { isTTY?: boolean }).isTTY
					? `${JSON.stringify(value.data)}\n`
					: `Recorded ${(value.data as unknown[]).length} traces.\n`,
			);
		else stdout.write(`${JSON.stringify(result, null, compact ? undefined : 2)}\n`);
		if (
			typeof result === 'object' &&
			result !== null &&
			'outcome' in result &&
			result.outcome === 'needs_clarification'
		)
			return 3;
		return isErrorResult(result) ? 1 : 0;
	} catch (cause) {
		return fail(String(cause), 1);
	} finally {
		await options.closeContext?.(context);
	}
}

function renderShortSkill<TCtx>(options: ToolCliOptions<TCtx>): string {
	const bin = options.bin;
	const tool = options.tools[0];
	return [
		`# ${bin} cheat sheet`,
		'',
		'Install (Linux/macOS):',
		'curl -fsSL https://raw.githubusercontent.com/GhostPawJS/souls/main/install.sh | sh',
		'Install (Windows):',
		'irm https://raw.githubusercontent.com/GhostPawJS/souls/main/install.ps1 | iex',
		'',
		`Version: ${options.version}`,
		`${bin} --version`,
		'',
		'Command help:',
		`${bin} --help`,
		'',
		'List tools:',
		`${bin} tools`,
		'',
		'Inspect parameters:',
		`${bin} describe ${tool?.name ?? '<tool>'}`,
		'',
		'Call a tool with JSON:',
		`${bin} call ${tool?.name ?? '<tool>'} '${JSON.stringify(tool ? schemaExample(tool.inputSchema, tool.name) : {})}'`,
		'',
		'Start the MCP server:',
		`${bin} mcp`,
		'',
		'Full skill and parameter tables:',
		`${bin} skill`,
		'',
		'List workflow guides:',
		`${bin} skill --list`,
		...(options.commands?.guides?.[0]
			? [`Read a guide: ${bin} skill ${options.commands.guides[0].name}`]
			: []),
		'',
		'Compact cheat sheet:',
		`${bin} skill --short`,
		'',
		`Create or upgrade: ${bin} --db ./souls.db migrate`,
		`Prevent writes: ${bin} --read-only mcp`,
		'Use --json for structured output; -q, --quiet suppresses stdout.',
		'',
	].join('\n');
}
